import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/widgets/atoms.dart';
import 'package:workpulse/features/deployments/data/file_deploy_recipe_source.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';
import 'pipelines_settings_test.dart' show tapKey;

String statusOf(WidgetTester tester, String name) =>
    tester.widget<StatusPill>(find.byKey(Key('deploySecrets.status.$name'))).label;

void main() {
  group('Settings → Pipelines → Deploy from this machine — secrets', () {
    Future<(ProviderContainer, FakeDeploySecretBindingStore, FakeVaultRepo)> open(
      WidgetTester tester, {
      Map<String, String>? recipes,
      DeployRecipeSource? source,
      bool unlock = true,
    }) async {
      final settings = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': true};
      final bindings = FakeDeploySecretBindingStore();
      final vault = FakeVaultRepo();
      final c = await pumpApp(
        tester,
        settings: settings,
        overrides: [
          deploySecretBindingStoreProvider.overrideWithValue(bindings),
          deployRecipeSourceProvider.overrideWithValue(source ?? FakeDeployRecipeSource(recipes)),
          vaultRepoProvider.overrideWithValue(vault),
        ],
      );
      if (unlock) await tester.runAsync(() => c.read(vaultSessionProvider.notifier).unlock(vault.passphrase));
      await tapKey(tester, 'nav.settings');
      await tapKey(tester, 'settings.tab.pipelines');
      await tester.ensureVisible(find.byKey(const Key('deploySecrets.recipe')));
      await tester.pumpAndSettle();
      return (c, bindings, vault);
    }

    Future<void> pickEnv(WidgetTester tester, String env) async {
      // Mid-screen: at the top edge the title bar would take the tap.
      await Scrollable.ensureVisible(tester.element(find.text(env).last), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(find.text(env).last);
      await tester.pumpAndSettle();
    }

    testWidgets('lists the recipe variables with Bound / Missing; picking an entry binds it', (tester) async {
      final (_, bindings, _) = await open(tester);
      expect(
        find.textContaining('~/projects/nestofar/.workpulse/deploy.yml · 3 variable(s)'),
        findsOneWidget,
      );

      // staging: nothing bound yet.
      for (final n in ['DATABASE_URL', 'STRIPE_SECRET_KEY', 'SSH_DEPLOY_KEY']) {
        expect(statusOf(tester, n), 'Missing');
      }

      await pickEnv(tester, 'prod');
      expect(statusOf(tester, 'DATABASE_URL'), 'Bound');
      expect(statusOf(tester, 'STRIPE_SECRET_KEY'), 'Bound');
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Missing');
      expect(find.text('MySQL primary'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('deploySecrets.pick.SSH_DEPLOY_KEY')));
      await tester.tap(find.byKey(const Key('deploySecrets.pick.SSH_DEPLOY_KEY')));
      await tester.pumpAndSettle();
      // Only prod entries are offered, by label; no values.
      expect(find.text('Staging server'), findsNothing);
      await tester.tap(find.text('api-1 SSH key').last);
      await tester.pumpAndSettle();
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Bound');
      final saved = await tester.runAsync(() => bindings.watch('nestofar').first);
      expect(
        saved!.where((b) => b.envVar == 'SSH_DEPLOY_KEY').single,
        const DeploySecretBinding(
          projectId: 'nestofar',
          environment: VaultEnv.prod,
          envVar: 'SSH_DEPLOY_KEY',
          vaultEntryId: 'nestofar-ssh-prod',
        ),
      );
      expect(find.textContaining('s3cr3t'), findsNothing);

      await tapKey(tester, 'deploySecrets.unbind.SSH_DEPLOY_KEY');
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Missing');
    });

    testWidgets('Bind a server profile fills the key variable from a server in Servers', (tester) async {
      final (_, bindings, _) = await open(tester);
      await pickEnv(tester, 'prod');
      await tester.ensureVisible(find.byKey(const Key('deploySecrets.bindServer')));
      await tester.tap(find.byKey(const Key('deploySecrets.bindServer')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bindServer.dialog')), findsOneWidget);
      // The project's prod server comes first; the field is guessed from the name.
      expect(find.textContaining('api-1 · deploy@api-1.nestofar.com'), findsOneWidget);
      expect(find.text('Bind 1 variable'), findsOneWidget);
      await tester.tap(find.byKey(const Key('bindServer.save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bindServer.dialog')), findsNothing);
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Bound');
      expect(find.text('api-1 · SSH key'), findsOneWidget);
      final saved = await tester.runAsync(() => bindings.watch('nestofar').first);
      final key = saved!.where((b) => b.envVar == 'SSH_DEPLOY_KEY' && b.environment == VaultEnv.prod).single;
      expect(key.server, (serverId: 'nestofar-api-1', field: ServerSecretField.key));
      // Variables left as is keep their vault entries.
      expect(statusOf(tester, 'DATABASE_URL'), 'Bound');
    });

    testWidgets('missing values are typed, saved to the vault and bound', (tester) async {
      final (_, bindings, vault) = await open(tester);
      // staging binds nothing: all three are missing; the key looks like a server.
      expect(find.byKey(const Key('deploySecrets.missing')), findsOneWidget);
      expect(find.textContaining('SSH_DEPLOY_KEY look like a server connection'), findsOneWidget);
      final save = find.byKey(const Key('deploySecrets.saveValues'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'nothing typed');

      for (final (name, value) in [
        ('DATABASE_URL', 'postgres://app@db/nest'),
        ('STRIPE_SECRET_KEY', 'sk_test_123456789'),
      ]) {
        final field = find.byKey(Key('deploySecrets.value.$name'));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pump();
      }
      expect(find.text('Save 2 to vault and bind'), findsOneWidget);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(find.textContaining('Saved 2 values to the vault and bound'), findsOneWidget);
      expect(statusOf(tester, 'DATABASE_URL'), 'Bound');
      expect(statusOf(tester, 'STRIPE_SECRET_KEY'), 'Bound');
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Missing');
      expect(find.byKey(const Key('deploySecrets.value.DATABASE_URL')), findsNothing, reason: 'bound now');

      final entries = (await tester.runAsync(() => vault.list('nestofar', env: VaultEnv.staging)))!
          .valueOrNull!;
      final db = entries.singleWhere((e) => e.label == 'DATABASE_URL');
      expect(db.kind, SecretKind.url);
      expect((await tester.runAsync(() => vault.reveal(db.id)))!.valueOrNull, 'postgres://app@db/nest');
      expect(entries.singleWhere((e) => e.label == 'STRIPE_SECRET_KEY').kind, SecretKind.apiKey);
      final saved = (await tester.runAsync(() => bindings.watch('nestofar').first))!;
      expect(
        saved
            .singleWhere((b) => b.envVar == 'DATABASE_URL' && b.environment == VaultEnv.staging)
            .vaultEntryId,
        db.id,
      );
    });

    testWidgets('each variable has a placeholder and an info button that says how to get it', (tester) async {
      await open(tester);
      final field = tester.widget<TextField>(find.byKey(const Key('deploySecrets.value.SSH_DEPLOY_KEY')));
      expect(field.decoration!.hintText, contains('PRIVATE KEY'));
      final info = find.byKey(const Key('deploySecrets.info.var.SSH_DEPLOY_KEY'));
      expect(tester.widget<IconButton>(info).tooltip, contains('never the .pub file'));
      expect(find.byKey(const Key('deploySecrets.info.value.SSH_DEPLOY_KEY')), findsOneWidget);
      await tester.ensureVisible(info);
      await tester.tap(info);
      await tester.pump(const Duration(milliseconds: 400));
      final dialog = find.byKey(const Key('deploySecrets.info.dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('ssh-keygen -t ed25519')),
        findsOneWidget,
      );
      await tester.tap(find.text('Got it'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(dialog, findsNothing);
    });

    testWidgets('Paste .env fills only the missing variables', (tester) async {
      await open(tester);
      await tester.ensureVisible(find.byKey(const Key('deploySecrets.pasteEnv')));
      await tester.tap(find.byKey(const Key('deploySecrets.pasteEnv')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('deploySecrets.pasteEnv.text')),
        '# prod\nDATABASE_URL="postgres://x"\nAPP_NAME=Nest\n',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('deploySecrets.pasteEnv.fill')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Filled 1 of 3 from the pasted .env; ignored 1 name'), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const Key('deploySecrets.value.DATABASE_URL')));
      expect(field.controller!.text, 'postgres://x');
      expect(field.obscureText, isTrue, reason: 'values stay hidden');
      expect(find.text('Save 1 to vault and bind'), findsOneWidget);
    });

    testWidgets('locked vault: values can\'t be typed or saved', (tester) async {
      await open(tester, unlock: false);
      expect(find.textContaining('Unlock the vault (Vault screen) to save values'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('deploySecrets.value.DATABASE_URL'))).enabled,
        isFalse,
      );
      expect(
        tester.widget<OutlinedButton>(find.byKey(const Key('deploySecrets.pasteEnv'))).onPressed,
        isNull,
      );
    });

    testWidgets('the recipe line says where the recipe was read', (tester) async {
      await open(tester, source: _GitHubLike());
      expect(
        find.textContaining('alfinjiji/nestofar-be on GitHub (default branch) · 3 variable(s)'),
        findsOneWidget,
      );
    });

    testWidgets('a deleted vault entry shows Missing', (tester) async {
      final (c, _, vault) = await open(tester);
      await tester.runAsync(() => vault.delete('nestofar-mysql-prod'));
      c.invalidate(vaultEntriesProvider('nestofar'));
      await tester.pumpAndSettle();
      await pickEnv(tester, 'prod');
      expect(statusOf(tester, 'DATABASE_URL'), 'Missing');
      expect(find.text('Entry deleted: pick another'), findsOneWidget);
      expect(statusOf(tester, 'STRIPE_SECRET_KEY'), 'Bound');
    });

    testWidgets('locked vault: bindings show Locked, pickers are disabled', (tester) async {
      await open(tester, unlock: false);
      await pickEnv(tester, 'prod');
      expect(find.textContaining('Unlock the vault (Vault screen) to pick entries'), findsOneWidget);
      expect(statusOf(tester, 'DATABASE_URL'), 'Locked');
      expect(statusOf(tester, 'SSH_DEPLOY_KEY'), 'Missing');
      final picker = tester.widget<DropdownButton<String>>(
        find.byKey(const Key('deploySecrets.pick.DATABASE_URL')),
      );
      expect(picker.onChanged, isNull);
    });

    testWidgets('a prod-only recipe: a fixed prod label; old bindings are listed apart to remove', (
      tester,
    ) async {
      const recipe = 'version: 1\ncommand: ./scripts/deploy.sh\nenvironments: [prod]\nenv: [SSH_HOST]\n';
      final (_, bindings, _) = await open(tester, recipes: {'nestofar': recipe});
      expect(find.byKey(const Key('deploySecrets.env.fixed')), findsOneWidget);
      expect(find.textContaining('deploys to prod'), findsOneWidget);
      // The seed binds DATABASE_URL and STRIPE_SECRET_KEY for prod: no longer in the recipe.
      expect(find.byKey(const Key('deploySecrets.stale')), findsOneWidget);
      expect(find.textContaining("2 bindings for prod the deploy doesn't use any more"), findsOneWidget);
      expect(find.byKey(const Key('deploySecrets.missing')), findsOneWidget);
      expect(find.byKey(const Key('deploySecrets.value.SSH_HOST')), findsOneWidget);
      expect(find.byKey(const Key('deploySecrets.value.DATABASE_URL')), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('deploySecrets.removeStale')));
      await tester.tap(find.byKey(const Key('deploySecrets.removeStale')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploySecrets.stale')), findsNothing);
      final left = (await tester.runAsync(() => bindings.watch('nestofar').first))!;
      expect(left.where((b) => b.environment == VaultEnv.prod).map((b) => b.envVar), isEmpty);
    });

    testWidgets('Bind a server profile can add a server on the spot', (tester) async {
      await open(tester);
      await tester.ensureVisible(find.byKey(const Key('deploySecrets.bindServer')));
      await tester.tap(find.byKey(const Key('deploySecrets.bindServer')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('bindServer.addServer')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('server.host')), findsOneWidget);
    });

    testWidgets('a host bound to an SSH key entry says Wrong entry', (tester) async {
      const recipe = 'version: 1\ncommand: ./deploy.sh\nenvironments: [prod]\nenv: [DEPLOY_HOST]\n';
      final (_, bindings, _) = await open(tester, recipes: {'nestofar': recipe});
      await tester.runAsync(
        () => bindings.bind(
          const DeploySecretBinding(
            projectId: 'nestofar',
            environment: VaultEnv.prod,
            envVar: 'DEPLOY_HOST',
            vaultEntryId: 'nestofar-ssh-prod',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(statusOf(tester, 'DEPLOY_HOST'), 'Wrong entry');
      expect(find.byKey(const Key('deploySecrets.wrong.DEPLOY_HOST')), findsOneWidget);
    });

    testWidgets('a broken recipe shows its error; variables can be added by hand', (tester) async {
      await open(tester, recipes: {'nestofar': 'version: 1\ncommand: a: b\n'});
      final error = find.byKey(const Key('deploySecrets.recipeError'));
      expect(error, findsOneWidget);
      expect(
        find.descendant(
          of: error,
          matching: find.textContaining('~/projects/nestofar/.workpulse/deploy.yml: line 2: '),
        ),
        findsOneWidget,
      );

      final field = find.byKey(const Key('deploySecrets.addName'));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'bad-name');
      await tester.pump();
      await tapKey(tester, 'deploySecrets.add');
      expect(find.textContaining('Use A-Z, 0-9 and _'), findsOneWidget);
      expect(find.byKey(const Key('deploySecrets.var.bad-name')), findsNothing);

      await tester.enterText(field, 'API_TOKEN');
      await tester.pump();
      await tapKey(tester, 'deploySecrets.add');
      expect(find.byKey(const Key('deploySecrets.var.API_TOKEN')), findsOneWidget);
      expect(statusOf(tester, 'API_TOKEN'), 'Missing');
      expect(find.text('Added here'), findsOneWidget);
    });
  });

  group('FileDeployRecipeSource', () {
    test('reads the clone\'s recipe; none is Ok(null); errors name the file', () async {
      final home = await Directory.systemTemp.createTemp('wp-home-');
      addTearDown(() => home.delete(recursive: true));
      final source = FileDeployRecipeSource(home: home.path);
      const project = Project(id: 'x', name: 'x', localPath: '~/x');
      expect((await source.load(const Project(id: 'x', name: 'x'))).valueOrNull, isNull);
      expect((await source.load(project)).valueOrNull, isNull);

      final file = File('${home.path}/x/.workpulse/deploy.yml');
      await file.create(recursive: true);
      await file.writeAsString('version: 1\ncommand: ./deploy.sh\nenvironments: [prod]\nenv: [A_B]\n');
      expect((await source.load(project)).valueOrNull?.env, ['A_B']);

      await file.writeAsString('version: 1\nenvironments: [prod]\n');
      final r = await source.load(project);
      expect((r as Err<DeployRecipe?, AppFailure>).error.message, startsWith('~/x/.workpulse/deploy.yml: '));
      expect(r.error.message, contains('"command"'));
    });
  });
}

/// The seeded recipes, as if read from GitHub's default branch.
class _GitHubLike implements DeployRecipeSource {
  final _fake = FakeDeployRecipeSource();
  @override
  Future<AppResult<DeployRecipe?>> load(Project project) async => switch (await _fake.load(project)) {
    Ok(value: final r?) => Ok(r.withOrigin('alfinjiji/nestofar-be on GitHub (default branch)')),
    final other => other,
  };
}
