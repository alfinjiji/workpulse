import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Expects [text] to fail with a message containing every part of [parts].
void rejects(String text, List<String> parts, {String file = kDeployRecipePath}) {
  expect(
    () => parseDeployRecipe(text, file: file),
    throwsA(
      isA<FormatException>().having((e) => e.message, 'message', allOf([for (final p in parts) contains(p)])),
    ),
  );
}

void main() {
  group('parseDeployRecipe', () {
    test('parses a valid recipe', () {
      final r = parseDeployRecipe('''
# Deploy recipe
version: 1
command: "make deploy ENV=\$DEPLOY_ENV"
environments:
  - staging
  - prod
env: [DATABASE_URL, API_KEY, _X1]
''');
      expect(r.command, r'make deploy ENV=$DEPLOY_ENV');
      expect(r.environments, [VaultEnv.staging, VaultEnv.prod]);
      expect(r.env, ['DATABASE_URL', 'API_KEY', '_X1']);
    });

    test('env is optional', () {
      final r = parseDeployRecipe('version: 1\ncommand: ./deploy.sh\nenvironments: [staging]\n');
      expect(r.env, isEmpty);
      expect(r.allows(VaultEnv.prod), isFalse);
    });

    test('the seeded recipes parse', () {
      for (final text in Seed.deployRecipes.values) {
        expect(parseDeployRecipe(text).env, isNotEmpty);
      }
    });

    test('missing command names the file', () {
      rejects('version: 1\nenvironments: [prod]\n', [
        '/repo/.workpulse/deploy.yml:',
        '"command"',
      ], file: '/repo/.workpulse/deploy.yml');
      rejects('version: 1\ncommand: "  "\nenvironments: [prod]\n', ['.workpulse/deploy.yml:', '"command"']);
    });

    test('bad env name', () {
      rejects('version: 1\ncommand: x\nenvironments: [prod]\nenv: [database_url]\n', [
        '.workpulse/deploy.yml:',
        '"database_url" is not a valid variable name',
      ]);
      rejects('version: 1\ncommand: x\nenvironments: [prod]\nenv: [A, A]\n', ['"A" is listed twice']);
    });

    test('unknown version', () {
      rejects('version: 3\ncommand: x\nenvironments: [prod]\n', [
        '.workpulse/deploy.yml:',
        '"version" must be 1 or 2, got 3',
      ]);
      rejects('command: x\nenvironments: [prod]\n', ['"version" must be 1 or 2, got null']);
    });

    test('unknown environment', () {
      rejects('version: 1\ncommand: x\nenvironments: [dev]\n', ['unknown environment "dev"']);
    });

    test('malformed YAML reports the line', () {
      rejects('version: 1\ncommand: a: b\nenvironments: [prod]\n', [
        '.workpulse/deploy.yml: line 2: ',
        'Mapping values are not allowed',
      ]);
      rejects('version: 1\ncommand: x\n  bad: indent\n', ['.workpulse/deploy.yml: line 3: ']);
      rejects('version: 1\n\tcommand: x\n', ['line 2: ', 'tab']);
      // An unclosed list is reported where the parser gives up.
      rejects('version: 1\ncommand: x\nenvironments: [prod\nenv: []\n', ['line 5: ', "expected ','"]);
    });

    test('unknown keys report the line', () {
      rejects('version: 1\ncommand: x\nenvironments: [prod]\nsecrets: [A]\n', [
        'line 4',
        'unknown key "secrets"',
      ]);
    });

    test('empty file or not a map', () {
      rejects('', ['.workpulse/deploy.yml: the file is empty']);
      rejects('# only a comment\n', ['the file is empty']);
      rejects('- a\n- b\n', ['line 1', 'expected keys']);
    });
  });

  group('FakeDeploySecretBindingStore', () {
    const b = DeploySecretBinding(
      projectId: 'p',
      environment: VaultEnv.staging,
      envVar: 'API_KEY',
      vaultEntryId: 'p-api-staging',
    );

    test('binds, replaces per variable and environment, and unbinds', () async {
      final store = FakeDeploySecretBindingStore(const []);
      expect(await store.bind(b), isA<Ok<void, AppFailure>>());
      final other = DeploySecretBinding(
        projectId: 'p',
        environment: VaultEnv.prod,
        envVar: 'API_KEY',
        vaultEntryId: 'p-api-prod',
      );
      await store.bind(other);
      await store.bind(
        const DeploySecretBinding(
          projectId: 'p',
          environment: VaultEnv.staging,
          envVar: 'API_KEY',
          vaultEntryId: 'x',
        ),
      );
      expect((await store.watch('p').first).map((b) => b.vaultEntryId), unorderedEquals(['x', 'p-api-prod']));
      expect(await store.watch('q').first, isEmpty);
      await store.unbind('p', VaultEnv.staging, 'API_KEY');
      expect(await store.watch('p').first, [other]);
    });

    test('rejects dev, bad names and empty ids', () async {
      final store = FakeDeploySecretBindingStore(const []);
      DeploySecretBinding with_({VaultEnv env = VaultEnv.staging, String name = 'A', String id = 'e'}) =>
          DeploySecretBinding(projectId: 'p', environment: env, envVar: name, vaultEntryId: id);
      expect(await store.bind(with_(env: VaultEnv.dev)), isA<Err<void, AppFailure>>());
      expect(await store.bind(with_(name: 'a-b')), isA<Err<void, AppFailure>>());
      expect(await store.bind(with_(id: '')), isA<Err<void, AppFailure>>());
      expect(await store.watch('p').first, isEmpty);
    });
  });

  group('FakeDeployRecipeSource', () {
    test('no clone or no recipe is Ok(null); parse errors name the file', () async {
      final source = FakeDeployRecipeSource({'nestofar': 'version: 3\n'});
      expect((await source.load(Seed.coreBe)).valueOrNull, isNull);
      expect((await source.load(const Project(id: 'nestofar', name: 'nestofar'))).valueOrNull, isNull);
      final r = await source.load(Seed.nestofar);
      expect(r, isA<Err<DeployRecipe?, AppFailure>>());
      expect(
        (r as Err<DeployRecipe?, AppFailure>).error.message,
        startsWith('~/projects/nestofar/.workpulse/deploy.yml:'),
      );
      expect((await FakeDeployRecipeSource().load(Seed.nestofar)).valueOrNull?.env, contains('DATABASE_URL'));
    });
  });
}
