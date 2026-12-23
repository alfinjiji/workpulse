import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/shell/sidebar.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  Future<FakeHostedAppRepo> open(WidgetTester tester) async {
    final repo = FakeHostedAppRepo();
    final container = await pumpApp(tester, overrides: [hostedAppRepoProvider.overrideWithValue(repo)]);
    container.read(appSettingsProvider.notifier).update((s) => s.copyWith(hostedAppsEnabled: true));
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoute.hosted.path);
    await tester.pumpAndSettle();
    return repo;
  }

  test('the preview is off by default and never offered without Docker', () {
    expect(sidebarRoutes(Capabilities.linux), isNot(contains(AppRoute.hosted)));
    expect(sidebarRoutes(Capabilities.linux, hosted: true), contains(AppRoute.hosted));
    expect(sidebarRoutes(Capabilities.android, hosted: true), isNot(contains(AppRoute.hosted)));
  });

  testWidgets('the route is closed while the preview is off', (tester) async {
    final container = await pumpApp(tester);
    container.read(routerProvider).go(AppRoute.hosted.path);
    await tester.pumpAndSettle();
    expect(find.text('No hosted apps yet'), findsNothing);
  });

  testWidgets('adding an app installs it and shows its status, with no approve button', (tester) async {
    final repo = await open(tester);
    expect(find.text('No hosted apps yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('hosted.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('hosted.add.folder')), '/srv/demo');
    await tester.pump();
    await tester.tap(find.byKey(const Key('hosted.add.next')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('hosted.add.setting.PUBLIC_URL')),
      'https://app.example.test',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('hosted.add.next')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Installed.'), findsOneWidget);
    expect(repo.installed, contains('demo'));

    await tester.tap(find.byKey(const Key('hosted.add.cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hosted.app.demo')), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('Open approvals'), findsOneWidget);
    expect(find.textContaining(RegExp('^Approve')), findsNothing);

    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hosted.confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Stopped'), findsOneWidget);
  });
}
