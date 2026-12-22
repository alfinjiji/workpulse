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

    await tester.ensureVisible(find.byKey(const Key('server.test')));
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
    await tester.ensureVisible(find.byKey(const Key('server.test')));
    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection test passed'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('server.host')), 'b.example.com');
    await tester.pump();
    expect(find.textContaining('Connection test passed'), findsNothing);
  });

  Future<void> unlockVault(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('vault.unlock')));
    await tester.enterText(find.byKey(const Key('vault.passphrase')), 'correct horse');
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
  }

  testWidgets('Add server: pick another project and a command to run on connect', (tester) async {
    final c = await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.text('+ Add server'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server.project')));
    await tester.pumpAndSettle();
    final projects = (await tester.runAsync(() => c.read(projectsProvider.future)))!;
    final other = projects.firstWhere((p) => p.id != 'nestofar');
    await tester.tap(find.text(other.name).last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('server.name')), 'web');
    await tester.enterText(find.byKey(const Key('server.host')), '203.0.113.9');
    await tester.enterText(find.byKey(const Key('server.startup')), 'cd /srv/project/current && exec bash');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('server.test')));
    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('signed in as deploy'), findsOneWidget);
    await unlockVault(tester);
    await tester.tap(find.byKey(const Key('server.save')));
    await tester.pumpAndSettle();

    final servers = (await tester.runAsync(() => c.read(serverRepoProvider).watchServers().first))!;
    final saved = servers.firstWhere((s) => s.name == 'web');
    expect(saved.projectId, other.id);
    expect(saved.id, '${other.id}-web');
    expect(saved.startupCommand, 'cd /srv/project/current && exec bash');
    final entries = (await tester.runAsync(() => c.read(vaultRepoProvider).list(other.id)))!.valueOrNull!;
    expect(entries.map((e) => e.id), contains(saved.vaultRef));
  });

  testWidgets('Edit server: keeps the stored key and pin; changing only the command needs no test', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.byKey(const Key('server.menu.nestofar-api-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit…'));
    await tester.pumpAndSettle();

    expect(find.text('Edit server'), findsOneWidget);
    expect(find.text('Keep the stored key'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('server.startup')), 'cd /srv/api && exec bash');
    await tester.pump();
    await unlockVault(tester);
    final save = find.byKey(const Key('server.save'));
    expect(tester.widget<ButtonStyleButton>(save).enabled, isTrue);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final servers = (await tester.runAsync(() => c.read(serverRepoProvider).watchServers().first))!;
    final api = servers.firstWhere((s) => s.id == 'nestofar-api-1');
    expect(api.startupCommand, 'cd /srv/api && exec bash');
    expect(api.vaultRef, 'nestofar-ssh-prod');
    expect(api.hostKeyFingerprint, Seed.servers().first.hostKeyFingerprint);
  });

  testWidgets('Edit server: a new host needs a passing test before saving', (tester) async {
    await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.byKey(const Key('server.menu.nestofar-api-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit…'));
    await tester.pumpAndSettle();
    await unlockVault(tester);
    // The vault's other SSH keys load and join the key list.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('server.host')), 'api-2.nestofar.com');
    await tester.pump();
    final save = find.byKey(const Key('server.save'));
    expect(tester.widget<ButtonStyleButton>(save).enabled, isFalse);
    await tester.ensureVisible(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection test passed'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(save).enabled, isTrue);
  });

  testWidgets('Remove server asks first, then removes it', (tester) async {
    final c = await pumpApp(tester);
    await openTerminal(tester);
    await tester.tap(find.byKey(const Key('server.menu.nestofar-worker-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove…'));
    await tester.pumpAndSettle();
    expect(find.text('Remove worker-1?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('server.remove.confirm')));
    await tester.pumpAndSettle();

    final servers = (await tester.runAsync(() => c.read(serverRepoProvider).watchServers().first))!;
    expect(servers.map((s) => s.id), isNot(contains('nestofar-worker-1')));
    expect(find.byKey(const Key('server.nestofar-worker-1')), findsNothing);
  });
}
