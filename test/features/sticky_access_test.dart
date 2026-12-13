import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';
import '../helpers/recording_terminal.dart';

void main() {
  Future<List<Sticky>> stickies(WidgetTester tester, ProviderContainer c) async =>
      (await tester.runAsync(() => c.read(notesRepoProvider).watchStickies().first))!;

  Future<void> openBoard(WidgetTester tester, ProviderContainer c) async {
    c.read(routerProvider).go('/notes?view=sticky');
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool shift = true}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  group('full view', () {
    testWidgets('a click opens the whole sticky; arrows step, Copy copies, Esc closes', (tester) async {
      final links = RecordingLinkOpener();
      final c = await pumpApp(tester, links: links);
      await openBoard(tester, c);
      await tester.tap(find.byKey(const Key('sticky.s1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sticky.view')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('sticky.view')), matching: find.text('nestofar · Due 4/12')),
        findsOneWidget,
      );
      expect(find.text('1 of 5'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sticky.view.next')));
      await tester.pumpAndSettle();
      expect(find.text('2 of 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('5 of 5'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sticky.view.copy')));
      await tester.pumpAndSettle();
      expect(links.copied.single, 'Book dentist');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sticky.view')), findsNothing);
    });

    testWidgets('Edit updates the view; Delete can be undone', (tester) async {
      final c = await pumpApp(tester);
      await openBoard(tester, c);
      await tester.tap(find.byKey(const Key('sticky.s2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sticky.view.edit')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sticky.text')), 'Ask again on Monday');
      await tester.pump();
      await tester.tap(find.byKey(const Key('sticky.save')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SelectableText>(find.byKey(const Key('sticky.view.text'))).data,
        'Ask again on Monday',
      );

      await tester.tap(find.byKey(const Key('sticky.view.delete')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sticky.view')), findsNothing);
      expect((await stickies(tester, c)).any((s) => s.id == 's2'), isFalse);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await stickies(tester, c)).any((s) => s.id == 's2'), isTrue);
    });
  });

  group('top bar panel', () {
    testWidgets('Ctrl+Shift+S over a focused terminal opens the panel and sends the shell nothing', (
      tester,
    ) async {
      final shell = RecordingTerminalLauncher();
      final c = await pumpApp(tester, overrides: [terminalLauncherProvider.overrideWithValue(shell)]);
      await tester.runAsync(() => c.read(terminalTabsProvider.notifier).openHost(Seed.nestofar));
      c.read(routerProvider).go('/terminal');
      await tester.pumpAndSettle();
      // Plain Ctrl+S reaches the shell, so the terminal has the keyboard.
      await press(tester, LogicalKeyboardKey.keyS, shift: false);
      expect(shell.sent, [0x13]);
      shell.sent.clear();
      await press(tester, LogicalKeyboardKey.keyS);
      expect(find.byKey(const Key('stickyPanel')), findsOneWidget);
      expect(shell.sent, isEmpty);
    });

    testWidgets('opens from any screen, adds a sticky and closes on Esc or an outside click', (tester) async {
      final c = await pumpApp(tester, size: const Size(1100, 700));
      c.read(routerProvider).go('/settings');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('titlebar.stickies')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stickyPanel')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('stickyPanel.add')), 'Water the plants');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final added = (await stickies(tester, c)).singleWhere((s) => s.text == 'Water the plants');
      expect(added.projectId, c.read(selectedProjectProvider));
      expect(added.position, 5);
      expect(find.text('Water the plants'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stickyPanel')), findsNothing);

      await press(tester, LogicalKeyboardKey.keyS);
      expect(find.byKey(const Key('stickyPanel')), findsOneWidget);
      await tester.tapAt(const Offset(200, 500));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stickyPanel')), findsNothing);
    });

    testWidgets('This project narrows the list; a row opens the full view', (tester) async {
      await pumpApp(tester);
      await press(tester, LogicalKeyboardKey.keyS);
      expect(find.byKey(const Key('stickyPanel.s4')), findsOneWidget);
      await tester.tap(find.text('This project'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stickyPanel.s4')), findsNothing);
      await tester.tap(find.byKey(const Key('stickyPanel.s2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stickyPanel')), findsNothing);
      expect(find.text('2 of 3'), findsOneWidget);
    });

    testWidgets('Open sticky board goes to the board tab; no stickies is said plainly', (tester) async {
      final repo = FakeNotesRepo();
      for (final id in ['s1', 's2', 's3', 's4', 's5']) {
        await repo.deleteSticky(id);
      }
      final c = await pumpApp(tester, overrides: [notesRepoProvider.overrideWithValue(repo)]);
      await tester.tap(find.byKey(const Key('titlebar.stickies')));
      await tester.pumpAndSettle();
      expect(find.text('No stickies yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stickyPanel.board')));
      await tester.pumpAndSettle();
      expect(c.read(routerProvider).state.uri.toString(), '/notes?view=sticky');
      expect(find.text('Drag to reorder. Click to open.'), findsOneWidget);
    });
  });
}
