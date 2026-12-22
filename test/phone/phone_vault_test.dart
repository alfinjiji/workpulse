import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/android_window.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

class RecordingWindow extends AndroidWindow {
  RecordingWindow() : super(enabled: false);
  final secure = <bool>[];
  @override
  Future<void> setSecure(bool on) async => secure.add(on);
}

void main() {
  const phone = Size(390, 844);

  Future<void> openVault(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('phone.nav.vault')));
    await tester.pumpAndSettle();
  }

  Future<void> unlockWithPassphrase(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('vault.passphrase')), 'correct horse');
    await tester.pump();
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
  }

  testWidgets('phone: passphrase once, then the fingerprint opens the vault', (tester) async {
    final auth = FakeDeviceAuth();
    final keyring = MemorySecureStore();
    final window = RecordingWindow();
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      keyring: keyring,
      overrides: [
        deviceAuthProvider.overrideWithValue(auth),
        androidWindowProvider.overrideWithValue(window),
      ],
    );
    await openVault(tester);
    expect(find.byKey(const Key('vault.unlockDevice')), findsNothing);
    await unlockWithPassphrase(tester);
    expect(find.text('Lock now'), findsOneWidget);
    expect(await keyring.read(SecureKeys.vaultDeviceKey), isNotNull);
    expect(await keyring.read(SecureKeys.vaultKey), isNull, reason: 'never kept without the device check');
    expect(window.secure.last, isTrue);

    // Leaving the app locks the vault at once.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(c.read(vaultSessionProvider).unlocked, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(window.secure, containsAllInOrder([true, false]));

    // Back in the app, the locked card asks for the fingerprint by itself.
    expect(auth.asked, hasLength(1));
    expect(c.read(vaultSessionProvider).unlocked, isTrue);
  });

  testWidgets('phone: a cancelled fingerprint leaves the passphrase', (tester) async {
    final auth = FakeDeviceAuth(result: DeviceAuthResult.cancelled);
    final keyring = MemorySecureStore();
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      keyring: keyring,
      overrides: [
        deviceAuthProvider.overrideWithValue(auth),
        androidWindowProvider.overrideWithValue(RecordingWindow()),
      ],
    );
    await openVault(tester);
    await unlockWithPassphrase(tester);
    c.read(vaultSessionProvider.notifier).lock();
    await tester.pumpAndSettle();
    expect(auth.asked, hasLength(1), reason: 'asked by itself on the locked card');
    await tester.tap(find.byKey(const Key('vault.unlockDevice')));
    await tester.pumpAndSettle();
    expect(auth.asked, hasLength(2));
    expect(c.read(vaultSessionProvider).unlocked, isFalse);
    expect(find.byKey(const Key('vault.passphrase')), findsOneWidget);
  });

  testWidgets('phone: turning fingerprint unlock off forgets its key', (tester) async {
    final keyring = MemorySecureStore();
    await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      keyring: keyring,
      overrides: [
        deviceAuthProvider.overrideWithValue(FakeDeviceAuth()),
        androidWindowProvider.overrideWithValue(RecordingWindow()),
      ],
    );
    await openVault(tester);
    await unlockWithPassphrase(tester);
    expect(await keyring.read(SecureKeys.vaultDeviceKey), isNotNull);
    await tester.tap(find.byKey(const Key('phone.nav.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more.settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings.tab.vault')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('settings.biometricVault')));
    await tester.tap(find.byKey(const Key('settings.biometricVault')));
    await tester.pumpAndSettle();
    expect(await keyring.read(SecureKeys.vaultDeviceKey), isNull);
  });

  testWidgets('phone: Edit in a row menu saves over the entry', (tester) async {
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      overrides: [
        deviceAuthProvider.overrideWithValue(FakeDeviceAuth()),
        androidWindowProvider.overrideWithValue(RecordingWindow()),
      ],
    );
    await openVault(tester);
    await unlockWithPassphrase(tester);
    await tester.tap(find.byTooltip('More for MySQL primary'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vault.edit.nestofar-mysql-prod')));
    await tester.pumpAndSettle();
    expect(find.text('Edit credential'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('credential.username')), 'nest_admin');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('credential.save')));
    await tester.tap(find.byKey(const Key('credential.save')));
    await tester.pumpAndSettle();
    final entries = (await tester.runAsync(() => c.read(vaultRepoProvider).list('nestofar')))!.valueOrNull!;
    expect(entries.firstWhere((e) => e.id == 'nestofar-mysql-prod').username, 'nest_admin');
  });
}
