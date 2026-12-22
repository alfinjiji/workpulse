import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/file_saver.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';

import '../helpers/pump_app.dart';

void main() {
  Future<void> openVault(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('nav.vault')));
    await tester.pumpAndSettle();
  }

  Future<void> unlock(WidgetTester tester, [String pass = 'correct horse']) async {
    await tester.enterText(find.byKey(const Key('vault.passphrase')), pass);
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
  }

  testWidgets('locked: a wrong passphrase is rejected, the right one unlocks', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    expect(find.text('Vault is locked'), findsOneWidget);
    await unlock(tester, 'nope');
    expect(find.text(EncryptedVaultRepo.wrongPassphrase), findsOneWidget);
    await unlock(tester);
    expect(find.text('MySQL primary'), findsOneWidget);
    expect(find.text('Lock now'), findsOneWidget);
  });

  testWidgets('env chips filter with counts; search; project tabs', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    expect(find.text('7'), findsWidgets); // All 7
    await tester.tap(find.byKey(const Key('vault.env.prod')));
    await tester.pumpAndSettle();
    expect(find.text('MySQL primary'), findsOneWidget);
    expect(find.text('Stripe test key'), findsNothing);

    await tester.tap(find.byKey(const Key('vault.env.all')));
    await tester.enterText(find.byType(EditableText).last, 'stripe');
    await tester.pumpAndSettle();
    expect(find.text('Stripe secret key'), findsOneWidget);
    expect(find.text('Stripe test key'), findsOneWidget);
    expect(find.text('MySQL primary'), findsNothing);

    await tester.enterText(find.byType(EditableText).last, '');
    await tester.tap(find.byKey(const Key('vault.tab.core-be')));
    await tester.pumpAndSettle();
    expect(find.text('Postgres primary'), findsOneWidget);
  });

  testWidgets('reveal shows the secret; copy clears the clipboard afterwards', (tester) async {
    final links = RecordingLinkOpener();
    await pumpApp(tester, links: links);
    await openVault(tester);
    await unlock(tester);

    expect(find.text('sk_live_••••••••'), findsOneWidget);
    expect(find.text('ed25519 · SHA256:k3…Q9'), findsOneWidget); // SSH keys show their fingerprint
    await tester.tap(find.byTooltip('Reveal MySQL primary'));
    await tester.pumpAndSettle();
    expect(find.text('demo-nestofar-mysql-prod-s3cr3t'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy Stripe secret key'));
    await tester.pumpAndSettle();
    expect(links.copied, ['demo-nestofar-stripe-prod-s3cr3t']);
    expect(links.cleared, ['demo-nestofar-stripe-prod-s3cr3t']);
    expect(find.text('Copied "Stripe secret key". The clipboard clears in 30 s.'), findsOneWidget);
  });

  testWidgets('delete asks first, then removes the row', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    await tester.tap(find.byTooltip('Delete MySQL primary'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('MySQL primary'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete MySQL primary'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('vault.delete.confirm')));
    await tester.pumpAndSettle();
    expect(find.text('MySQL primary'), findsNothing);
    expect(find.text('Deleted "MySQL primary"'), findsOneWidget);
  });

  testWidgets('edit opens on the current values and saves over the same entry', (tester) async {
    final c = await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    await tester.tap(find.byTooltip('Edit MySQL primary'));
    await tester.pumpAndSettle();
    expect(find.text('Edit credential'), findsOneWidget);
    EditableText field(String key) => tester.widget<EditableText>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText)),
    );
    expect(field('credential.label').controller.text, 'MySQL primary');
    expect(field('credential.username').controller.text, 'nest_app');
    final before = (await tester.runAsync(() => c.read(vaultRepoProvider).reveal('nestofar-mysql-prod')))!;
    expect(field('credential.secret').controller.text, before.valueOrNull);

    await tester.enterText(find.byKey(const Key('credential.label')), 'MySQL primary (rotated)');
    await tester.enterText(find.byKey(const Key('credential.secret')), 'n3w-p4ssw0rd');
    await tester.pump();
    await tester.tap(find.byKey(const Key('credential.save')));
    await tester.pumpAndSettle();

    expect(find.text('Saved changes to "MySQL primary (rotated)"'), findsOneWidget);
    expect(find.text('MySQL primary (rotated)'), findsOneWidget);
    final after = (await tester.runAsync(() => c.read(vaultRepoProvider).reveal('nestofar-mysql-prod')))!;
    expect(after.valueOrNull, 'n3w-p4ssw0rd');
  });

  testWidgets('cancelling an edit changes nothing', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    await tester.tap(find.byTooltip('Edit MySQL primary'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('credential.label')), 'Something else');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('MySQL primary'), findsOneWidget);
    expect(find.text('Something else'), findsNothing);
  });

  testWidgets('Lock now hides everything again', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    await tester.tap(find.text('Lock now'));
    await tester.pumpAndSettle();
    expect(find.text('Vault is locked'), findsOneWidget);
    expect(find.text('MySQL primary'), findsNothing);
  });

  testWidgets('Add credential: kinds, generator, save to the chosen tab', (tester) async {
    await pumpApp(tester);
    await openVault(tester);
    await unlock(tester);
    await tester.tap(find.text('+ Add credential'));
    await tester.pumpAndSettle();
    expect(
      find.text('Encrypted on this device, then saved as a new row in the nestofar tab of your Sheet.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Prod').last);
    await tester.enterText(find.byKey(const Key('credential.label')), 'Redis password');
    await tester.enterText(find.byKey(const Key('credential.username')), 'default');
    await tester.tap(find.byTooltip('Generate strong password'));
    await tester.pumpAndSettle();
    final secret = tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('credential.secret')),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    expect(secret, hasLength(24));

    await tester.tap(find.byKey(const Key('credential.save')));
    await tester.pumpAndSettle();
    expect(find.text('Saved "Redis password" to the nestofar tab'), findsOneWidget);
    expect(find.text('Redis password'), findsOneWidget);
  });

  test('auto-lock fires after the idle time', () {
    fakeAsync((async) {
      final c = ProviderContainer(
        overrides: [
          githubDemoProvider.overrideWithValue(true),
          settingsStoreProvider.overrideWithValue(MemorySettingsStore()),
          secureStoreProvider.overrideWithValue(MemorySecureStore()),
          demoLatencyProvider.overrideWithValue(Duration.zero),
          vaultAutoLockProvider.overrideWithValue(const Duration(minutes: 15)),
        ],
      );
      unawaited(c.read(vaultSessionProvider.notifier).unlock('correct horse'));
      async.flushMicrotasks();
      async.elapse(Duration.zero);
      expect(c.read(vaultSessionProvider).unlocked, isTrue);
      async.elapse(const Duration(minutes: 14));
      c.read(vaultSessionProvider.notifier).touch(); // activity resets the timer
      async.elapse(const Duration(minutes: 14));
      expect(c.read(vaultSessionProvider).unlocked, isTrue);
      async.elapse(const Duration(minutes: 2));
      expect(c.read(vaultSessionProvider).unlocked, isFalse);
      expect(c.read(vaultRepoProvider).isUnlocked, isFalse);
      c.dispose();
    });
  });

  group('setup and recovery', () {
    testWidgets('first run: passphrase rules, then the recovery key must be saved', (tester) async {
      final repo = FakeVaultRepo()..startEmpty();
      final files = RecordingFileSaver();
      await pumpApp(tester, files: files, overrides: [vaultRepoProvider.overrideWithValue(repo)]);
      await openVault(tester);
      expect(find.text('Set up the vault'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('vault.newPassphrase')), 'short');
      await tester.enterText(find.byKey(const Key('vault.confirmPassphrase')), 'short');
      await tester.pump();
      await tester.tap(find.byKey(const Key('vault.create')));
      await tester.pumpAndSettle();
      expect(find.text('Use at least 12 characters'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('vault.newPassphrase')), 'a long passphrase');
      await tester.enterText(find.byKey(const Key('vault.confirmPassphrase')), 'a long passphrase');
      await tester.pump();
      await tester.tap(find.byKey(const Key('vault.create')));
      await tester.pumpAndSettle();
      expect(find.text(FakeVaultRepo.demoRecoveryKey), findsOneWidget);

      // Continue stays disabled until the key is saved to a file.
      await tester.tap(find.byKey(const Key('vault.recoveryDone')));
      await tester.pumpAndSettle();
      expect(find.text('Save your recovery key'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vault.saveRecovery')));
      await tester.pumpAndSettle();
      expect(files.saved['workpulse-recovery-key.txt'], contains(FakeVaultRepo.demoRecoveryKey));
      await tester.tap(find.byKey(const Key('vault.recoveryDone')));
      await tester.pumpAndSettle();
      expect(find.text('Lock now'), findsOneWidget);
    });

    testWidgets('the recovery key unlocks instead of the passphrase', (tester) async {
      await pumpApp(tester);
      await openVault(tester);
      await tester.tap(find.byKey(const Key('vault.useRecovery')));
      await tester.pumpAndSettle();
      await unlock(tester, FakeVaultRepo.demoRecoveryKey);
      expect(find.text('Lock now'), findsOneWidget);

      // Forgot the passphrase: the vault offers to set a new one.
      expect(find.byKey(const Key('vault.recoveryNotice')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vault.setNewPassphrase')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Set a new passphrase'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('vault.newPassphrase')), 'a brand new phrase');
      await tester.enterText(find.byKey(const Key('vault.confirmPassphrase')), 'a brand new phrase');
      await tester.pump();
      await tester.tap(find.byKey(const Key('vault.change')));
      await tester.pumpAndSettle();
      expect(find.text('Save your new recovery key'), findsOneWidget);
      expect(find.byKey(const Key('vault.recoveryNotice')), findsNothing);
    });

    testWidgets('remember on this device stores the key and unlocks on the next start', (tester) async {
      final keyring = MemorySecureStore();
      final settings = MemorySettingsStore();
      await settings.write(AppSettingsController.key, const AppSettings(rememberVault: true).toJson());
      var c = await pumpApp(tester, settings: settings, keyring: keyring);
      await openVault(tester);
      await unlock(tester);
      expect(await keyring.read(SecureKeys.vaultKey), FakeVaultRepo.demoRecoveryKey);

      // Next launch: a fresh (locked) repo is unlocked from the keyring.
      c.dispose();
      c = await pumpApp(tester, settings: settings, keyring: keyring);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await openVault(tester);
      expect(c.read(vaultSessionProvider).unlocked, isTrue);

      // Turning it off forgets the key.
      c.read(appSettingsProvider.notifier).update((s) => s.copyWith(rememberVault: false));
      await tester.pumpAndSettle();
      expect(await keyring.read(SecureKeys.vaultKey), isNull);
    });

    testWidgets('Settings → change passphrase re-encrypts, then needs the new key saved', (tester) async {
      final repo = FakeVaultRepo();
      final files = RecordingFileSaver();
      await pumpApp(tester, files: files, overrides: [vaultRepoProvider.overrideWithValue(repo)]);
      await openVault(tester);
      await unlock(tester);
      await tester.tap(find.byKey(const Key('nav.settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.tab.vault')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.changePassphrase')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('vault.newPassphrase')), 'brand new passphrase');
      await tester.enterText(find.byKey(const Key('vault.confirmPassphrase')), 'brand new passphrase');
      await tester.pump();
      await tester.tap(find.byKey(const Key('vault.change')));
      await tester.pumpAndSettle();
      expect(repo.passphrase, 'brand new passphrase');
      expect(find.text('Save your new recovery key'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vault.saveRecovery')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vault.recoveryDone')));
      await tester.pumpAndSettle();
      expect(find.text('Save your new recovery key'), findsNothing);
      expect(files.saved, hasLength(1));
    });
  });
}
