import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  Future<void> openTerminal(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pumpAndSettle();
  }

  testWidgets('prod Connect asks first; Cancel opens nothing', (tester) async {
    await pumpApp(tester);
    await openTerminal(tester);
    final api = find.byKey(const Key('server.nestofar-api-1'));
    await tester.tap(find.descendant(of: api, matching: find.text('Connect')));
    await tester.pumpAndSettle();

    expect(find.text('Open a shell on nestofar api-1?'), findsOneWidget);
    expect(find.text('deploy@api-1.nestofar.com:22'), findsOneWidget);
    expect(find.text('pinned · must match to connect'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('No sessions open'), findsOneWidget);

    await tester.tap(find.descendant(of: api, matching: find.text('Connect')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to prod'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // dialog fades out
    expect(find.text('PRODUCTION'), findsOneWidget);
    expect(find.text('PROD · api-1'), findsOneWidget);
    await tester.tap(find.text('Disconnect'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Add server: lists ~/.ssh keys, needs a passing test and an unlocked vault, then saves', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.text('+ Add server'));
    await tester.pumpAndSettle();

    expect(find.text('id_ed25519'), findsOneWidget);
    expect(find.text('nestofar_deploy'), findsOneWidget);
    expect(find.byKey(const Key('server.keyPassphrase')), findsOneWidget); // id_ed25519 has a passphrase
    await tester.tap(find.byKey(const Key('server.key.~/.ssh/nestofar_deploy')));
    await tester.pump();
    expect(find.byKey(const Key('server.keyPassphrase')), findsNothing);

    await tester.enterText(find.byKey(const Key('server.name')), 'worker-2');
    await tester.enterText(find.byKey(const Key('server.host')), '203.0.113.31');
    await tester.pump();

    final save = find.byKey(const Key('server.save'));
    expect(tester.widget<ButtonStyleButton>(save).enabled, isFalse); // not tested yet

    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection test passed'), findsOneWidget);
    expect(find.textContaining('will be pinned'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(save).enabled, isFalse); // vault still locked
    expect(
      find.text('Unlock the vault to save this server. Its key or password is stored there.'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byKey(const Key('vault.unlock')));
    await tester.enterText(find.byKey(const Key('vault.passphrase')), 'correct horse');
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    // Real async: the fakes use zero-length timers the test clock won't fire.
    final servers = (await tester.runAsync(() => c.read(serverRepoProvider).watchServers().first))!;
    final saved = servers.firstWhere((s) => s.name == 'worker-2');
    expect(saved.env, VaultEnv.prod);
    expect(saved.hostKeyFingerprint, startsWith('SHA256:'));
    final entries = (await tester.runAsync(() => c.read(vaultRepoProvider).list('nestofar')))!.valueOrNull!;
    final key = entries.firstWhere((e) => e.id == saved.vaultRef);
    expect(key.label, 'worker-2 SSH key');
    expect(key.kind, SecretKind.sshKey);
    expect(find.byKey(const Key('server.nestofar-worker-2')), findsOneWidget);
  });

  testWidgets('changing the host after a test requires testing again', (tester) async {
    await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.text('+ Add server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('server.name')), 'x');
    await tester.enterText(find.byKey(const Key('server.host')), 'a.example.com');
    await tester.pump();
    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection test passed'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('server.host')), 'b.example.com');
    await tester.pump();
    expect(find.textContaining('Connection test passed'), findsNothing);
  });
}
