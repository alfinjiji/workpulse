import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/features/settings/presentation/settings_page.dart';

import '../helpers/pump_app.dart';
import 'phone_screens_test.dart' show phone;

void main() {
  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('phone.nav.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more.settings')));
    await tester.pumpAndSettle();
  }

  testWidgets('phone settings open on a grouped index with a status per section', (tester) async {
    await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    await openSettings(tester);
    expect(find.byKey(const Key('settings.index')), findsOneWidget);
    expect(find.byKey(const Key('settings.tab.accounts')), findsOneWidget);
    for (final t in ['servers', 'vault', 'notifications', 'updates']) {
      expect(find.byKey(Key('settings.status.$t')), findsOneWidget, reason: t);
    }
    expect(find.textContaining('Locked'), findsOneWidget);
    expect(find.text('CONNECTIONS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a section opens full screen; app bar back and system back return to the index', (
    tester,
  ) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    await openSettings(tester);

    await tester.tap(find.byKey(const Key('settings.tab.servers')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.section.servers')), findsOneWidget);
    expect(find.text('Ask before connecting to prod'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('phone.appBar')), matching: find.text('Servers')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('phone.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.index')), findsOneWidget);
    expect(c.read(routerProvider).state.uri.path, AppRoute.settings.path);

    await tester.tap(find.byKey(const Key('settings.tab.vault')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.index')), findsOneWidget);

    await tester.tap(find.byKey(const Key('phone.back')));
    await tester.pumpAndSettle();
    expect(c.read(routerProvider).state.uri.path, AppRoute.more.path);
  });

  testWidgets('a link from another screen lands on its section; More starts at the index', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(settingsTabProvider.notifier).select(SettingsTab.notifications);
    c.read(routerProvider).go(AppRoute.settings.path);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.section.notifications')), findsOneWidget);

    await openSettings(tester);
    expect(find.byKey(const Key('settings.index')), findsOneWidget);
  });

  testWidgets('every phone settings section fits a small phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: const Size(320, 640));
    c.read(routerProvider).go(AppRoute.settings.path);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'index');
    for (final t in [
      SettingsTab.accounts,
      SettingsTab.servers,
      SettingsTab.vault,
      SettingsTab.notifications,
      SettingsTab.updates,
    ]) {
      c.read(settingsTabProvider.notifier).select(t);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('settings.section.${t.name}')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: t.name);
    }
  });
}
