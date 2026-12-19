import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../core/github_sync_test.dart' show FakeGitHub;
import '../helpers/pump_app.dart';
import 'phone_notes_layout_test.dart' show smallPhone;

void main() {
  testWidgets('a new phone says its vault may be on the way, and can look again', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var checks = 0;
    final c = await pumpApp(
      tester,
      capabilities: Capabilities.android,
      size: smallPhone,
      overrides: [
        vaultRepoProvider.overrideWithValue(FakeVaultRepo()..startEmpty()),
        githubSyncRepoProvider.overrideWithValue(FakeGitHub().repo()),
        vaultExistsProvider.overrideWith((ref) async {
          checks++;
          return false;
        }),
      ],
    );
    c.read(routerProvider).go('/vault');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('vault.otherDevice')), findsOneWidget);
    expect(find.textContaining('A vault created here would be a separate one'), findsOneWidget);
    expect(find.textContaining('reach GitHub'), findsOneWidget);

    final before = checks;
    await tester.ensureVisible(find.byKey(const Key('vault.checkAgain')));
    await tester.tap(find.byKey(const Key('vault.checkAgain')));
    await tester.pumpAndSettle();
    expect(checks, before + 1);
    expect(find.byKey(const Key('vault.newPassphrase')), findsOneWidget);
  });
}
