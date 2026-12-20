import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';

import '../helpers/pump_app.dart';

/// A phone in portrait, as in the design (design/android-companion.html).
const phone = Size(390, 844);

/// Every screen a phone can reach, as `location` → its key part.
const phoneLocations = [
  '/board',
  '/pulls',
  '/servers',
  '/vault',
  '/more',
  '/notes?view=notes',
  '/notes?view=todos',
  '/notes?view=sticky',
  '/notifications',
  '/settings',
  '/update',
];

void main() {
  testWidgets('the phone layout has a bottom bar and no sidebar', (tester) async {
    await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    expect(find.byKey(const Key('phone.nav')), findsOneWidget);
    expect(find.byKey(const Key('phone.appBar')), findsOneWidget);
    expect(find.byKey(const Key('nav.board')), findsNothing);
    expect(find.byKey(const Key('titlebar.dragArea')), findsNothing);
  });

  for (final location in phoneLocations) {
    testWidgets('$location fits a phone', (tester) async {
      final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
      c.read(routerProvider).go(location);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(c.read(routerProvider).state.uri.path, Uri.parse(location).path);
    });
  }

  testWidgets('the tabs switch screens and back returns to the board', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    final router = c.read(routerProvider);
    for (final (key, route) in [
      ('pulls', AppRoute.pulls),
      ('servers', AppRoute.servers),
      ('vault', AppRoute.vault),
      ('more', AppRoute.more),
      ('board', AppRoute.board),
    ]) {
      await tester.tap(find.byKey(Key('phone.nav.$key')));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, route.path);
    }
    await tester.tap(find.byKey(const Key('phone.nav.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more.settings')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoute.settings.path);
    await tester.tap(find.byKey(const Key('phone.back')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoute.more.path);
  });

  testWidgets('a wide window keeps the desktop layout', (tester) async {
    await pumpApp(tester, capabilities: Capabilities.android, size: const Size(1200, 800));
    expect(find.byKey(const Key('phone.nav')), findsNothing);
  });

  /// Opens a dialog from [location] by tapping [open] (a key), on a phone.
  Future<void> openDialog(WidgetTester tester, String location, Finder open) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(routerProvider).go(location);
    await tester.pumpAndSettle();
    await tester.tap(open.first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Finder keyStarting(String prefix) => find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(prefix),
  );

  testWidgets('new task fits a phone', (tester) async {
    await openDialog(tester, '/board', find.byKey(const Key('board.new')));
    expect(find.byKey(const Key('dialog.header')), findsOneWidget);
  });

  testWidgets('a task opens full screen on a phone', (tester) async {
    await openDialog(tester, '/board', keyStarting('card.'));
    expect(find.byKey(const Key('dialog.header')), findsOneWidget);
  });

  testWidgets('long-press moves a card to another column', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(routerProvider).go('/board');
    await tester.pumpAndSettle();
    final card = keyStarting('card.').first;
    final id = (tester.widget(card).key! as ValueKey<String>).value.substring('card.'.length);
    await tester.longPress(card);
    await tester.pumpAndSettle();
    final target = keyStarting('board.moveTo.')
        .evaluate()
        .map((e) => e.widget as ListTile)
        .firstWhere((t) => t.enabled);
    await tester.tap(find.byWidget(target));
    await tester.pumpAndSettle();
    expect(find.text('Moved to ${(target.title! as Text).data}'), findsOneWidget);
    expect(find.byKey(Key('card.$id')), findsNothing, reason: 'it left this column');
  });

  testWidgets('add server fits a phone', (tester) async {
    await openDialog(tester, '/servers', find.byKey(const Key('servers.add')));
  });

  testWidgets('new todo fits a phone', (tester) async {
    await openDialog(tester, '/notes?view=todos', find.byKey(const Key('notes.new')));
  });

  testWidgets('a PR opens its detail and merge asks first', (tester) async {
    await openDialog(tester, '/pulls', keyStarting('pr.'));
    expect(find.byKey(const Key('pulls.detail')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pulls.merge')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('merge.confirm')), findsOneWidget);
  });

  testWidgets('stickies, notes and todos are one tap away on every screen', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    final router = c.read(routerProvider);
    for (final (view, from) in [('sticky', '/board'), ('notes', '/vault'), ('todos', '/settings')]) {
      router.go(from);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('phone.shortcut.$view')));
      await tester.pumpAndSettle();
      expect(router.state.uri.toString(), '${AppRoute.notes.path}?view=$view');
      final button = tester.widget<IconButton>(find.byKey(Key('phone.shortcut.$view')));
      expect(button.isSelected, isTrue, reason: 'the open view is lit');
    }
  });

  testWidgets('the app bar shortcuts fit a small phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: const Size(320, 640));
    for (final location in ['/board', '/pulls', '/notes?view=todos', '/settings']) {
      c.read(routerProvider).go(location);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: location);
      expect(find.byKey(const Key('phone.shortcut.sticky')), findsOneWidget);
    }
  });
}
