import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/usage/presentation/system_page.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/note_images.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/notes/presentation/notes_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

Future<void> go(WidgetTester tester, String nav) async {
  await tester.tap(find.byKey(Key('nav.$nav')));
  await tester.pumpAndSettle();
}

String path(ProviderContainer c) => c.read(routerProvider).state.uri.path;

void main() {
  group('Settings', () {
    testWidgets('toggles persist and drive behaviour (confirm prod, auto-lock)', (tester) async {
      final store = MemorySettingsStore();
      final c = await pumpApp(tester, settings: store);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.servers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings.server.nestofar-api-1')), findsOneWidget);
      expect(c.read(confirmProdProvider), isTrue);
      await tester.tap(find.byKey(const Key('switch.Ask before connecting to prod')));
      await tester.pumpAndSettle();
      expect(c.read(confirmProdProvider), isFalse);
      expect((store.values[AppSettingsController.key]! as Map)['confirmProd'], isFalse);
    });

    testWidgets('restores saved settings', (tester) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'autoLockMinutes': 60};
      final c = await pumpApp(tester, settings: store);
      expect(c.read(appSettingsProvider).autoLockMinutes, 60);
    });

    testWidgets('notification switches and do-not-disturb hours', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.notifications')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('switch.Board changes by others')));
      await tester.tap(find.byKey(const Key('switch.Do not disturb')));
      await tester.pumpAndSettle();
      final s = c.read(appSettingsProvider);
      expect(s.notifies(NotificationCategory.board), isFalse);
      expect(s.dnd, isTrue);
      expect(find.text('22:00'), findsOneWidget);
    });

    testWidgets('Sign out returns to the sign-in screen', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.signOut')));
      await tester.pumpAndSettle();
      expect(path(c), AppRoute.login.path);
    });

    testWidgets('Updates tab shows the banner and links to the update screen', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      expect(find.text('Version 1.2.0 is available. You have 1.1.3.'), findsWidgets);
      await tester.tap(find.text('View update'));
      await tester.pumpAndSettle();
      expect(path(c), AppRoute.update.path);
    });
  });

  group('Notifications', () {
    testWidgets('filters, actions and mark all read', (tester) async {
      final c = await pumpApp(tester);
      await tester.tap(find.byKey(const Key('titlebar.bell')));
      await tester.pumpAndSettle();
      expect(find.text('5 new'), findsOneWidget);

      await tester.tap(find.byKey(const Key('notifications.filter.prs')));
      await tester.pumpAndSettle();
      expect(find.text('Checks failed on PR #70'), findsOneWidget);
      expect(find.text('nestofar-cache-1 restarted 3 times'), findsNothing);

      await tester.tap(find.text('Open PR').first);
      await tester.pumpAndSettle();
      expect(path(c), AppRoute.pulls.path);

      await tester.tap(find.byKey(const Key('titlebar.bell')));
      await tester.pumpAndSettle();
      expect(find.text('4 new'), findsOneWidget); // the acted-on one is read
      await tester.tap(find.text('Mark all read'));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^\d+ new$')), findsNothing);
      expect(find.byKey(const Key('titlebar.unreadDot')), findsNothing);
    });

    testWidgets('Clear all asks first, then empties the list', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('titlebar.bell')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notifications.clearAll')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Checks failed on PR #70'), findsOneWidget);

      await tester.tap(find.byKey(const Key('notifications.clearAll')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('notifications.clearAll.confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Checks failed on PR #70'), findsNothing);
      expect(find.byKey(const Key('titlebar.unreadDot')), findsNothing);
    });
  });

  group('System page', () {
    Future<void> openStorage(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('system.tab.storage')));
      await tester.pumpAndSettle();
    }

    testWidgets('breakdowns, by-project table, and cleanup frees what it says', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('sidebar.resources')));
      await tester.pumpAndSettle();
      expect(find.text('Docker (nestofar containers + engine)'), findsOneWidget);
      await openStorage(tester);
      await tester.dragUntilVisible(
        find.text('Not linked to a project'),
        find.byType(TabBody),
        const Offset(0, -300),
      );
      expect(find.text('Not linked to a project'), findsOneWidget);
      expect(find.text('Clean up safe items · 14.5 GB'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('usage.cleanSafe')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('usage.cleanSafe')));
      await tester.pumpAndSettle();
      expect(find.text('Freed 14.5 GB'), findsOneWidget);
      expect(find.text('Clean up safe items · 0 B'), findsOneWidget);
    });

    testWidgets('opens with no project running (regression: grey screen)', (tester) async {
      final engine = FakeDockerEngine(running: const {});
      await pumpApp(
        tester,
        overrides: [
          projectSwitcherProvider.overrideWithValue(FakeProjectSwitcher(FakeComposeRunner(engine))),
        ],
      );
      await tester.tap(find.byKey(const Key('sidebar.resources')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('System'), findsWidgets);
      await openStorage(tester);
      expect(find.text('Docker'), findsWidgets);
      expect(find.text('Docker disk usage'), findsOneWidget);
    });

    testWidgets('volumes are reviewed one by one; in-use ones are kept', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('sidebar.resources')));
      await tester.pumpAndSettle();
      await openStorage(tester);
      expect(find.text('2.3 GB · 3 orphaned'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('usage.reviewVolumes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('usage.reviewVolumes')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('In use'), findsNWidgets(2));
      expect(find.byKey(const Key('volume.core-be_pgdata.remove')), findsNothing);

      await tester.tap(find.byKey(const Key('volume.nestofar_redis.remove')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('volume.nestofar_redis.confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('volume.nestofar_redis')), findsNothing);
      expect(find.text('Freed 819.2 MB'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('1.5 GB · 2 orphaned'), findsOneWidget);
    });
  });

  group('Update', () {
    testWidgets('sidebar tile: Update now downloads, installs with apt, then offers a restart', (
      tester,
    ) async {
      final updater = FakeUpdater();
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(updater)]);
      // "Available" is the sidebar tile's job; the top bar stays out of the way.
      expect(find.byKey(const Key('update.banner')), findsNothing);
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('WorkPulse 1.2.0 · you have 1.1.3'), findsOneWidget);

      await tester.tap(find.byKey(const Key('update.tile.update')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(updater.downloaded, isTrue);
      expect(updater.installed, isTrue);
      expect(find.text('Update installed'), findsOneWidget);
      expect(find.text('WorkPulse 1.2.0 is installed. Restart to start using it.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('update.tile.restart')));
      await tester.pumpAndSettle();
      expect(updater.restarted, isTrue);
    });

    testWidgets('the tile can be hidden until the next version', (tester) async {
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(FakeUpdater())]);
      await tester.tap(find.byKey(const Key('update.tile.dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update.tile')), findsNothing);
    });

    testWidgets('a cancelled password prompt shows why and offers Try again', (tester) async {
      final updater = FakeUpdater()
        ..installFailure = const AuthFailure('Update cancelled: the password prompt was closed.');
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(updater)]);
      await tester.tap(find.byKey(const Key('update.tile.update')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(
        find.text('Update to 1.2.0 failed: Update cancelled: the password prompt was closed.'),
        findsOneWidget,
      );
      expect(find.text('Update failed'), findsOneWidget);
      expect(updater.installed, isFalse);

      updater.installFailure = null;
      await tester.tap(find.byKey(const Key('update.tile.retry')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(updater.installed, isTrue);
    });

    testWidgets('Check now says there is an update', (tester) async {
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(FakeUpdater())]);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.checkNow')));
      await tester.pumpAndSettle();
      expect(find.text('WorkPulse 1.2.0 is available. You have 1.1.3.'), findsOneWidget);
      expect(find.text('Update now'), findsWidgets);
    });

    testWidgets('Check now says when already up to date', (tester) async {
      await pumpApp(
        tester,
        overrides: [updaterProvider.overrideWithValue(FakeUpdater(currentVersion: '1.2.0'))],
      );
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.checkNow')));
      await tester.pumpAndSettle();
      expect(find.text("You're up to date. WorkPulse 1.2.0 is the latest version."), findsOneWidget);
      expect(find.textContaining("You're up to date · checked"), findsOneWidget);
    });

    testWidgets('Check now says why a check failed', (tester) async {
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(_OfflineUpdater())]);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.checkNow')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't check for updates: Network unavailable"), findsOneWidget);
    });

    testWidgets('Update page: notes, Update button, and the manual apt steps', (tester) async {
      final links = RecordingLinkOpener();
      final updater = FakeUpdater();
      await pumpApp(tester, links: links, overrides: [updaterProvider.overrideWithValue(updater)]);
      await tester.tap(find.byKey(const Key('update.tile.whatsNew')));
      await tester.pumpAndSettle();
      expect(find.text('WorkPulse 1.2.0'), findsOneWidget);
      expect(find.text('Sticky board due dates'), findsOneWidget); // release notes rendered
      expect(find.text('sudo apt install ./workpulse_1.2.0_amd64.deb'), findsOneWidget);

      await tester.tap(find.text('Download workpulse_1.2.0_amd64.deb'));
      await tester.pumpAndSettle();
      expect(links.opened.single.toString(), 'https://github.com/alfinjiji/workpulse/releases/tag/v1.2.0');

      await tester.tap(find.byTooltip('Copy command'));
      await tester.pumpAndSettle();
      expect(links.copied.single, 'sudo apt install ./workpulse_1.2.0_amd64.deb');

      await tester.tap(find.byKey(const Key('update.page.update')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(updater.installed, isTrue);
      expect(find.text('Version 1.2.0 is installed.'), findsOneWidget);
    });

    testWidgets('a development build only points at GitHub', (tester) async {
      final updater = FakeUpdater()..installKind = InstallKind.dev;
      await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(updater)]);
      expect(find.text('Update now'), findsNothing);
      await tester.tap(find.byKey(const Key('update.tile.whatsNew')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Development build'), findsOneWidget);
      expect(find.byKey(const Key('update.command')), findsNothing);
    });

    testWidgets('a failed check shows the error and retries', (tester) async {
      final c = await pumpApp(tester, overrides: [updaterProvider.overrideWithValue(_OfflineUpdater())]);
      await go(tester, 'settings');
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network unavailable'), findsWidgets);
      c.read(routerProvider).go(AppRoute.update.path);
      await tester.pumpAndSettle();
      expect(find.text("Couldn't check for updates"), findsOneWidget);
      expect(find.text('Network unavailable'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('Notes', () {
    testWidgets('list shows pinned first; editing autosaves; task chip opens the board', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'notes');
      expect(find.text('PINNED'), findsOneWidget);
      expect(find.byKey(const Key('note.title')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('note.title')), 'S3 rollout plan');
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsOneWidget);
      final notes = (await tester.runAsync(() => c.read(notesRepoProvider).watchNotes().first))!;
      expect(notes.any((n) => n.title == 'S3 rollout plan'), isTrue);

      await tester.tap(find.widgetWithText(ActionChip, '#58'));
      await tester.pumpAndSettle();
      expect(path(c), AppRoute.board.path);
      expect(find.text('Guest upload size limit per tenant'), findsNothing);
      // The card itself opens.
      expect(find.text('Edit task'), findsOneWidget);
      expect(find.text('S3 multipart uploads for videos'), findsWidgets);
    });

    testWidgets('delete asks first, removes the note, and Undo brings it back', (tester) async {
      final c = await pumpApp(tester, size: const Size(1100, 860));
      await go(tester, 'notes');
      Future<List<Note>> notes() async =>
          (await tester.runAsync(() => c.read(notesRepoProvider).watchNotes().first))!;
      final before = await notes();
      final first = sortNotes(before).first;

      // Typing then deleting must not let autosave write the note back.
      await tester.enterText(find.byKey(const Key('note.title')), 'About to go');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note.delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await notes()).length, before.length);

      await tester.tap(find.byKey(const Key('note.delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note.confirmDelete')));
      await tester.pumpAndSettle();
      expect((await notes()).any((n) => n.id == first.id), isFalse);
      expect(find.text('Note deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await notes()).firstWhere((n) => n.id == first.id).title, 'About to go');

      // The list's ⋯ menu deletes too.
      final other = before.firstWhere((n) => n.id != first.id);
      await tester.tap(find.byKey(Key('note.menu.${other.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete note').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note.confirmDelete')));
      await tester.pumpAndSettle();
      expect((await notes()).any((n) => n.id == other.id), isFalse);
    });

    testWidgets('a sticky can be deleted from its card', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.text('Sticky board'));
      await tester.pumpAndSettle();
      final stickies = (await tester.runAsync(() => c.read(notesRepoProvider).watchStickies().first))!;
      final s = stickies.first;
      await tester.tap(find.byKey(Key('sticky.delete.${s.id}')));
      await tester.pump(const Duration(milliseconds: 400)); // the card opens on tap
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
      final after = (await tester.runAsync(() => c.read(notesRepoProvider).watchStickies().first))!;
      expect(after.any((x) => x.id == s.id), isFalse);
      expect(find.text('Sticky deleted'), findsOneWidget);
      // The Undo toast can be closed, and goes away on its own.
      expect(find.byIcon(Icons.close), findsWidgets);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Sticky deleted'), findsNothing);
    });

    testWidgets('list buttons bullet and number lines', (tester) async {
      String body() => tester.widget<TextField>(find.byKey(const Key('note.body'))).controller!.text;
      await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.note-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note.body')), 'milk');
      await tester.pump();
      await tester.tap(find.byTooltip('Bulleted list'));
      await tester.pumpAndSettle();
      expect(body(), '- milk');
      await tester.tap(find.byTooltip('Numbered list'));
      await tester.pumpAndSettle();
      expect(body(), '1. milk');
      await tester.tap(find.byTooltip('Numbered list'));
      await tester.pumpAndSettle();
      expect(body(), 'milk'); // toggled off
    });

    testWidgets('Enter continues a list; Enter on an empty item ends it', (tester) async {
      String body() => tester.widget<TextField>(find.byKey(const Key('note.body'))).controller!.text;
      await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.note-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note.body')), '1. milk');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(body(), '1. milk\n2. ');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(body(), '1. milk\n');
    });

    testWidgets('Copy note copies the title and body as Markdown', (tester) async {
      final links = RecordingLinkOpener();
      await pumpApp(tester, links: links);
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.note-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note.title')), 'Standup');
      await tester.enterText(find.byKey(const Key('note.body')), '- shipped #57');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note.copy')));
      await tester.pumpAndSettle();
      expect(links.copied.single, '# Standup\n\n- shipped #57\n');
      expect(find.text('Copied the note'), findsOneWidget);
    });

    testWidgets('the project picker moves a note to another project', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.project')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note.project.core-be')));
      await tester.pumpAndSettle();
      final notes = (await tester.runAsync(() => c.read(notesRepoProvider).watchNotes().first))!;
      expect(notes.firstWhere((n) => n.title == 'S3 multipart rollout').projectId, 'core-be');
    });

    testWidgets('Ctrl+V pastes a clipboard image into the note and shows it', (tester) async {
      String body() => tester.widget<TextField>(find.byKey(const Key('note.body'))).controller!.text;
      final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('wp-img')))!;
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      );
      await pumpApp(
        tester,
        overrides: [
          clipboardImageProvider.overrideWithValue(_ClipboardWith(png)),
          noteImagesRootProvider.overrideWith((_) async => dir),
        ],
      );
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.note-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note.body')), 'see:');
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      // The image is written with real file I/O: let it run, then rebuild.
      for (var i = 0; i < 10 && !body().contains('note-images/'); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      final src = RegExp(r'note-images/img-\d+\.png').firstMatch(body())![0]!;
      expect(body(), 'see:\n![pasted image]($src)\n');
      expect(File('${dir.path}/$src').readAsBytesSync(), png);
      expect(find.byKey(Key('note.image.$src')), findsOneWidget);
    });

    testWidgets('toolbar inserts Markdown; Preview renders it', (tester) async {
      await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.byKey(const Key('note.note-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note.body')), 'todo');
      await tester.tap(find.byTooltip('Checklist'));
      await tester.pumpAndSettle();
      expect(find.text('- [ ] todo'), findsOneWidget);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget); // rendered as a checklist
      expect(find.byKey(const Key('note.body')), findsNothing);
    });

    testWidgets('Pin to sticky board, then edit a sticky and reorder by drag', (tester) async {
      final c = await pumpApp(tester);
      await go(tester, 'notes');
      await tester.tap(find.byTooltip('Pin to sticky board'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sticky board'));
      await tester.pumpAndSettle();
      expect(find.text('→ open note'), findsNWidgets(2)); // seeded one + the new one

      await tester.tap(find.text('+ New sticky').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sticky.text')), 'Order pizza');
      await tester.pump();
      await tester.tap(find.byKey(const Key('sticky.save')));
      await tester.pumpAndSettle();
      expect(find.text('Order pizza'), findsOneWidget);

      await dragOnto(tester, find.byKey(const Key('sticky.s5')), find.byKey(const Key('sticky.s1')));
      final ids = (await tester.runAsync(() => c.read(notesRepoProvider).watchStickies().first))!
        ..sort((a, b) => a.position.compareTo(b.position));
      expect(ids.first.id, 's5');
    });
  });
}

class _OfflineUpdater extends FakeUpdater {
  @override
  Future<Release?> latest({bool prerelease = false}) async => throw const NetworkFailure();
}

class _ClipboardWith implements ClipboardImageReader {
  _ClipboardWith(this.png);
  final Uint8List png;

  @override
  Future<Uint8List?> readPng() async => png;
}
