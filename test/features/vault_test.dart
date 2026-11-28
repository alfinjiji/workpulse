import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(find.text('Wrong passphrase'), findsOneWidget);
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
}
