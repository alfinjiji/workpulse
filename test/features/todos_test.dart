import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';
import '../helpers/recording_terminal.dart';

void main() {
  Future<List<Todo>> todos(WidgetTester tester, ProviderContainer c) async =>
      (await tester.runAsync(() => c.read(notesRepoProvider).watchTodos().first))!;

  Future<ProviderContainer> openTodos(WidgetTester tester, {NotesRepo? repo}) async {
    final c = await pumpApp(tester, overrides: [if (repo != null) notesRepoProvider.overrideWithValue(repo)]);
    c.read(routerProvider).go('/notes?view=todos');
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool shift = true}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  group('Notes → Todos', () {
    testWidgets('shows overdue, open and completed; the circle completes and reopens', (tester) async {
      final c = await openTodos(tester);
      expect(find.text('OVERDUE (1)'), findsOneWidget);
      expect(find.text('OPEN (2)'), findsOneWidget);
      expect(find.text('COMPLETED (1)'), findsOneWidget);
      expect(find.text('Click the circle to complete or reopen a task'), findsOneWidget);
      // Only the first line of a longer task is listed.
      expect(find.text('Write release notes'), findsOneWidget);

      await tester.tap(find.byKey(const Key('todo.check.t1')));
      await tester.pumpAndSettle();
      expect(find.text('OVERDUE (1)'), findsNothing);
      expect(find.text('COMPLETED (2)'), findsOneWidget);
      expect((await todos(tester, c)).firstWhere((t) => t.id == 't1').doneAt, isNotNull);

      await tester.tap(find.byKey(const Key('todo.check.t1')));
      await tester.pumpAndSettle();
      expect(find.text('OVERDUE (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('todos.completed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todo.t4')), findsNothing);
    });

    testWidgets('a new task needs a title, takes the selected project and saves on Ctrl+Enter', (
      tester,
    ) async {
      final c = await openTodos(tester);
      await tester.tap(find.text('+ New task'));
      await tester.pumpAndSettle();
      FilledButton save() => tester.widget(find.byKey(const Key('todo.save')));
      expect(save().onPressed, isNull);
      await tester.enterText(find.byKey(const Key('todo.text')), 'Tag the release\nthen announce it');
      await tester.pump();
      expect(save().onPressed, isNotNull);
      await press(tester, LogicalKeyboardKey.enter, shift: false);
      expect(find.byKey(const Key('todo.text')), findsNothing);
      final added = (await todos(tester, c)).firstWhere((t) => t.firstLine == 'Tag the release');
      expect(added.projectId, c.read(selectedProjectProvider));
      expect(added.title, 'Tag the release\nthen announce it');
      expect(find.text('Tag the release'), findsOneWidget);
    });

    testWidgets('Edit changes the text; Delete asks first', (tester) async {
      final c = await openTodos(tester);
      await tester.tap(find.byKey(const Key('todo.edit.t3')));
      await tester.pumpAndSettle();
      expect(find.text('Edit task'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('todo.text')), 'Bump PHP to 8.4');
      await tester.pump();
      await tester.tap(find.byKey(const Key('todo.save')));
      await tester.pumpAndSettle();
      expect(find.text('Bump PHP to 8.4'), findsOneWidget);
      expect((await todos(tester, c)).firstWhere((t) => t.id == 't3').projectId, 'core-be');

      await tester.tap(find.byKey(const Key('todo.delete.t3')));
      await tester.pumpAndSettle();
      expect(find.text('Delete this task?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await todos(tester, c)).any((t) => t.id == 't3'), isTrue);

      await tester.tap(find.byKey(const Key('todo.delete.t3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('todo.confirmDelete')));
      await tester.pumpAndSettle();
      expect((await todos(tester, c)).any((t) => t.id == 't3'), isFalse);
    });

    testWidgets('an empty list offers a new task', (tester) async {
      final repo = FakeNotesRepo();
      for (final t in Seed.todos()) {
        await repo.deleteTodo(t.id);
      }
      await openTodos(tester, repo: repo);
      expect(find.text('Nothing to do'), findsOneWidget);
      await tester.tap(find.byKey(const Key('todos.emptyNew')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todo.text')), findsOneWidget);
    });
  });

  group('top bar panel', () {
    testWidgets('opens from any screen: quick add, complete, then Open todos', (tester) async {
      final shell = RecordingTerminalLauncher();
      final c = await pumpApp(
        tester,
        size: const Size(1100, 700),
        overrides: [terminalLauncherProvider.overrideWithValue(shell)],
      );
      expect(
        find.descendant(of: find.byKey(const Key('titlebar.todos')), matching: find.text('3')),
        findsOneWidget,
      );
      await tester.runAsync(() => c.read(terminalTabsProvider.notifier).openHost(Seed.nestofar));
      c.read(routerProvider).go('/terminal');
      await tester.pumpAndSettle();
      // Plain Ctrl+D (end of input) reaches the shell, so it has the keyboard.
      await press(tester, LogicalKeyboardKey.keyD, shift: false);
      expect(shell.sent, [0x04]);
      shell.sent.clear();
      await press(tester, LogicalKeyboardKey.keyD);
      expect(find.byKey(const Key('todoPanel')), findsOneWidget);
      expect(shell.sent, isEmpty);
      expect(find.text('Click the circle to complete'), findsOneWidget);
      // Done tasks are not listed.
      expect(find.byKey(const Key('todoPanel.t4')), findsNothing);

      await tester.enterText(find.byKey(const Key('todoPanel.add')), 'Ping the team');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Ping the team'), findsOneWidget);

      await tester.tap(find.byKey(const Key('todo.check.t3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todoPanel.t3')), findsNothing);

      await tester.tap(find.text('This project'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todoPanel.t1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('todoPanel.all')));
      await tester.pumpAndSettle();
      expect(c.read(routerProvider).state.uri.toString(), '/notes?view=todos');
      expect(find.byKey(const Key('todoPanel')), findsNothing);
    });

    testWidgets('the title button opens it and Esc closes it', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('titlebar.todos')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todoPanel')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todoPanel')), findsNothing);
    });
  });
}
