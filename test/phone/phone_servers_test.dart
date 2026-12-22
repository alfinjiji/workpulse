import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/file_saver.dart';
import 'package:workpulse/core/platform/android_window.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

const _pem = '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----';

void main() {
  const phone = Size(390, 844);

  Future<ProviderContainer> start(WidgetTester tester, {DeviceAuth? auth, RecordingFileSaver? files}) async {
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      files: files,
      overrides: [
        deviceAuthProvider.overrideWithValue(auth ?? FakeDeviceAuth()),
        androidWindowProvider.overrideWithValue(const AndroidWindow()),
      ],
    );
    await tester.runAsync(() => c.read(vaultSessionProvider.notifier).unlock('correct horse'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phone.nav.servers')));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> fillForm(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(const Key('servers.add')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('server.name')), name);
    await tester.enterText(find.byKey(const Key('server.host')), '$name.example.com');
    await tester.pump();
  }

  Future<void> testAndSave(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('server.test')));
    await tester.tap(find.byKey(const Key('server.test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection test passed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('server.save')));
    await tester.pumpAndSettle();
  }

  Future<List<VaultEntry>> entries(WidgetTester tester, ProviderContainer c) async =>
      (await tester.runAsync(() => c.read(vaultRepoProvider).list('nestofar')))!.valueOrNull!;

  Future<ServerProfile> saved(WidgetTester tester, ProviderContainer c, String name) async =>
      (await tester.runAsync(() => c.read(serverRepoProvider).watchServers().first))!
          .firstWhere((s) => s.name == name);

  testWidgets('phone: add a server with a pasted key', (tester) async {
    final c = await start(tester);
    await fillForm(tester, 'edge');
    await tester.ensureVisible(find.byKey(const Key('server.key.paste')));
    await tester.tap(find.byKey(const Key('server.key.paste')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('server.pem')), _pem);
    await tester.pump();
    await testAndSave(tester);
    final s = await saved(tester, c, 'edge');
    final key = (await entries(tester, c)).firstWhere((e) => e.id == s.vaultRef);
    expect(key.label, 'edge SSH key');
    expect((await tester.runAsync(() => c.read(vaultRepoProvider).reveal(key.id)))!.valueOrNull, _pem);
  });

  testWidgets('phone: a key file fills the pasted key', (tester) async {
    final files = RecordingFileSaver()..toOpen = _pem;
    await start(tester, files: files);
    await fillForm(tester, 'edge');
    await tester.ensureVisible(find.byKey(const Key('server.key.file')));
    await tester.tap(find.byKey(const Key('server.key.file')));
    await tester.pumpAndSettle();
    expect(find.text(_pem), findsOneWidget);
  });

  testWidgets('phone: reuse an SSH key already in the vault, no second copy', (tester) async {
    final c = await start(tester);
    final before = await entries(tester, c);
    final existing = before.firstWhere((e) => e.kind == SecretKind.sshKey);
    await fillForm(tester, 'edge');
    await tester.ensureVisible(find.byKey(Key('server.vaultKey.${existing.id}')));
    await tester.tap(find.byKey(Key('server.vaultKey.${existing.id}')));
    await tester.pumpAndSettle();
    await testAndSave(tester);
    expect((await saved(tester, c, 'edge')).vaultRef, existing.id);
    expect(await entries(tester, c), hasLength(before.length));
  });

  testWidgets('phone: prod needs the fingerprint, then opens full screen with extra keys', (tester) async {
    final auth = FakeDeviceAuth();
    final c = await start(tester, auth: auth);
    await tester.tap(find.byKey(const Key('servers.row.nestofar-api-1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to prod'));
    await tester.pumpAndSettle();
    expect(auth.asked.single, contains('api-1.nestofar.com'));
    expect(find.byKey(const Key('phone.nav')), findsNothing, reason: 'the terminal is full screen');
    expect(find.text('PROD'), findsOneWidget);
    expect(find.byKey(const Key('terminal.extraKeys')), findsNothing, reason: 'the shell opens unobstructed');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('terminal.keysToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('terminal.extraKeys')), findsOneWidget);
    expect(find.byTooltip('Hide keyboard'), findsOneWidget);

    final tab = c.read(terminalTabsProvider).active!;
    await tester.tap(find.byKey(const Key('terminal.key.Ctrl')));
    await tester.pump();
    expect(tab.ctrl.value, isTrue);
    expect(tab.applyCtrl('c'), '\x03');
    expect(tab.ctrl.value, isFalse, reason: 'one key only');
    expect(tab.applyCtrl('c'), 'c');

    await tester.tap(find.byKey(const Key('terminal.keysToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('terminal.extraKeys')), findsNothing);

    await tester.tap(find.byKey(const Key('phone.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone.nav')), findsOneWidget);
  });

  testWidgets('phone: a cancelled fingerprint does not connect to prod', (tester) async {
    final c = await start(tester, auth: FakeDeviceAuth(result: DeviceAuthResult.cancelled));
    await tester.tap(find.byKey(const Key('servers.row.nestofar-api-1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to prod'));
    await tester.pumpAndSettle();
    expect(c.read(terminalTabsProvider).tabs, isEmpty);
    expect(find.text('Not connected: the check was cancelled.'), findsOneWidget);
  });
}
