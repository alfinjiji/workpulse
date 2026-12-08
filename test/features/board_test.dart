import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/widgets/atoms.dart';
import 'package:workpulse/features/board/presentation/board_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  Finder inColumn(String column, Finder f) =>
      find.descendant(of: find.byKey(Key('column.$column')), matching: f);

  testWidgets('renders columns from Status options with cards, PR chips and drafts', (tester) async {
    await pumpApp(tester);
    for (final name in ['Todo', 'In progress', 'In review', 'Done']) {
      expect(find.text(name), findsWidgets);
    }
    expect(inColumn('todo', find.text('Guest upload size limit per tenant')), findsOneWidget);
    expect(inColumn('in-review', find.text('PR #69 · approved · 12/12 ✓')), findsOneWidget);
    expect(inColumn('todo', find.text('Draft')), findsOneWidget);
    expect(inColumn('todo', find.text('Convert to issue')), findsOneWidget);
    expect(find.text("Move didn't sync to GitHub"), findsOneWidget); // #67 from the seed
    expect(find.text('Local stack running'), findsOneWidget);
  });

  testWidgets('dragging a card to another column moves it', (tester) async {
    final repo = FakeGitHubBoardRepo();
    await pumpApp(tester, overrides: [boardRepoProvider.overrideWithValue(repo)]);
    const title = 'QR code for album invite';
    expect(inColumn('todo', find.text(title)), findsOneWidget);

    await dragOnto(tester, find.text(title), find.byKey(const Key('column.in-review')));

    expect(inColumn('in-review', find.text(title)), findsOneWidget);
    expect(inColumn('todo', find.text(title)), findsNothing);
    final moved = (await repo.watchBoard('nestofar').first).items.firstWhere((i) => i.title == title);
    expect(moved.statusOptionId, 'in-review');
  });

  testWidgets('a failed move shows Retry, and Retry re-sends it', (tester) async {
    final repo = FakeGitHubBoardRepo()..failWrites = true;
    await pumpApp(tester, overrides: [boardRepoProvider.overrideWithValue(repo)]);
    const title = 'Email digest of new photos';

    await dragOnto(tester, find.text(title), find.byKey(const Key('column.in-progress')));
    expect(find.text("Move didn't sync to GitHub"), findsNWidgets(2));

    repo.failWrites = false;
    final retry = find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(Column)).first,
      matching: find.text('Retry'),
    );
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text("Move didn't sync to GitHub"), findsOneWidget); // only the seeded #67 remains
  });

  testWidgets('filter by text and #number narrows the cards', (tester) async {
    await pumpApp(tester);
    await tester.enterText(find.byType(EditableText).first, '#58');
    await tester.pumpAndSettle();
    expect(find.text('S3 multipart uploads for videos'), findsOneWidget);
    expect(find.text('Guest upload size limit per tenant'), findsNothing);
  });

  testWidgets('Clear filters resets the field and shows every card again', (tester) async {
    final container = await pumpApp(tester);
    expect(find.byKey(const Key('board.clearFilters')), findsNothing);
    // Set from elsewhere (a note's task chip): the field shows it.
    container.read(boardFilterProvider.notifier).setQuery('#58');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byKey(const Key('board.filter')), matching: find.text('#58')),
      findsOneWidget,
    );
    expect(find.text('Guest upload size limit per tenant'), findsNothing);

    await tester.tap(find.byKey(const Key('board.clearFilters')));
    await tester.pumpAndSettle();
    expect(find.text('Guest upload size limit per tenant'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('board.filter')), matching: find.text('#58')),
      findsNothing,
    );
    expect(find.byKey(const Key('board.clearFilters')), findsNothing);
  });

  testWidgets('dropping a card on another puts it right before that card', (tester) async {
    final repo = FakeGitHubBoardRepo();
    await pumpApp(tester, overrides: [boardRepoProvider.overrideWithValue(repo)]);
    const moved = 'Email digest of new photos';
    const target = 'Guest upload size limit per tenant';

    await dragOnto(tester, find.text(moved), find.text(target));

    final titles = [for (final i in (await repo.watchBoard('nestofar').first).items) i.title];
    expect(titles.indexOf(moved), titles.indexOf(target) - 1);
    expect(tester.getTopLeft(find.text(moved)).dy, lessThan(tester.getTopLeft(find.text(target)).dy));
  });

  testWidgets('Done shows two cards and "Show N more"', (tester) async {
    await pumpApp(tester);
    expect(find.text('Show 10 more'), findsOneWidget);
    await tester.ensureVisible(find.text('Show 10 more'));
    await tester.tap(find.text('Show 10 more'));
    await tester.pumpAndSettle();
    expect(find.text('Show 10 more'), findsNothing);
    expect(find.text('Earlier task 45'), findsOneWidget);
  });

  testWidgets('New task creates an issue in the chosen column', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('New task'));
    await tester.pumpAndSettle();
    expect(find.text("Creates an issue in the repo and adds it to the board's Todo column."), findsOneWidget);

    final create = find.byKey(const Key('newTask.create'));
    expect(tester.widget<ButtonStyleButton>(create).onPressed, isNull); // title required

    await tester.enterText(find.byKey(const Key('newTask.title')), 'Add retry with backoff');
    await tester.enterText(find.byKey(const Key('newTask.body')), '- [ ] Retry 5 times');
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Retry 5 times'), findsOneWidget);

    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('Created #80 in Todo'), findsOneWidget);
    expect(inColumn('todo', find.text('Add retry with backoff')), findsOneWidget);
  });

  testWidgets('New task can add a draft from a column + button', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Add task to In progress'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft on board'));
    await tester.pumpAndSettle();
    expect(
      find.text("Adds a draft to the board's In progress column. You can convert it to an issue later."),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const Key('newTask.title')), 'Spike: video thumbnails');
    await tester.pump();
    await tester.tap(find.byKey(const Key('newTask.create')));
    await tester.pumpAndSettle();
    expect(find.text('Draft added to In progress'), findsOneWidget);
    expect(inColumn('in-progress', find.text('Spike: video thumbnails')), findsOneWidget);
  });

  testWidgets('Convert to issue turns a draft into a numbered issue', (tester) async {
    await pumpApp(tester);
    await tester.ensureVisible(find.text('Convert to issue')); // lanes scroll on their own
    await tester.pumpAndSettle();
    await tester.tap(find.text('Convert to issue'));
    await tester.pumpAndSettle();
    expect(find.text('Convert to issue'), findsNothing);
    expect(find.text('#80'), findsOneWidget);
  });

  testWidgets('switching project from the sidebar shows its board', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('project.core-be')));
    await tester.pumpAndSettle();
    expect(find.text('github.com/alfinjiji/core-be'), findsOneWidget);
    expect(find.text('Health endpoint'), findsOneWidget);
    expect(find.text('Local stack running'), findsNothing); // nestofar is the one running
  });

  testWidgets('clicking a card opens Edit task; Save writes only what changed', (tester) async {
    final repo = FakeGitHubBoardRepo();
    await pumpApp(tester, overrides: [boardRepoProvider.overrideWithValue(repo)]);
    const title = 'QR code for album invite';
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(find.text('Edit task'), findsOneWidget);
    final save = find.byKey(const Key('editTask.save'));
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull); // nothing changed yet

    await tester.enterText(find.byKey(const Key('editTask.title')), 'QR code for album invites');
    await tester.pump();
    await tester.tap(find.text('+ Add label'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('addValue.field')), 'frontend');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('Edit task'), findsNothing);
    expect(inColumn('todo', find.text('QR code for album invites')), findsOneWidget);
    final edited = (await repo.watchBoard('nestofar').first).items.firstWhere(
      (i) => i.title == 'QR code for album invites',
    );
    expect(edited.labels, contains('frontend'));
  });

  testWidgets('a conflict GitHub won shows a toast saying what changed', (tester) async {
    final repo = FakeGitHubBoardRepo();
    await pumpApp(tester, overrides: [boardRepoProvider.overrideWithValue(repo)]);
    final item = (await repo.watchBoard('nestofar').first).items.firstWhere((i) => i.number == 58);
    repo.emitConflict(
      SyncConflict(projectId: 'nestofar', item: item, type: OutboxOpType.editItem, changed: const ['title']),
    );
    await tester.pumpAndSettle();
    expect(find.text('#58 changed on GitHub (title); your edit was discarded.'), findsOneWidget);
  });

  testWidgets('Edit task opens the issue and the project card, and copies the link', (tester) async {
    final links = RecordingLinkOpener();
    await pumpApp(tester, links: links);
    await tester.tap(find.text('QR code for album invite'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('editTask.openIssue')));
    expect(links.opened.last.toString(), 'https://github.com/alfinjiji/nestofar/issues/64');
    await tester.tap(find.byKey(const Key('editTask.openProject')));
    expect(
      links.opened.last.toString(),
      'https://github.com/users/alfinjiji/projects/1?pane=issue&itemId=1064',
    );
    await tester.tap(find.byKey(const Key('editTask.copyLink')));
    await tester.pump();
    expect(links.copied.single, 'https://github.com/alfinjiji/nestofar/issues/64');
    expect(find.text('Link copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Copy link'), findsOneWidget);
  });

  testWidgets('labels show in their GitHub colours, also in the Labels filter', (tester) async {
    await pumpApp(tester);
    final chip = tester.widget<LabelChip>(find.widgetWithText(LabelChip, 'frontend'));
    expect(chip.hex, 'a2eeef');

    await tester.tap(find.byKey(const Key('board.labels')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('board.label.bug')));
    await tester.pumpAndSettle();
    expect(find.text('Fix timezone on event date'), findsOneWidget);
    expect(find.text('QR code for album invite'), findsNothing);
    expect(find.text('Labels · 1'), findsOneWidget);
  });
}
