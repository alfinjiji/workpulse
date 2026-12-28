import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

Deployment dep(
  int id,
  String env,
  String sha, {
  DeploymentState state = DeploymentState.success,
  int hoursAgo = 0,
}) {
  final at = DateTime.utc(2026, 12, 1).subtract(Duration(hours: hoursAgo));
  return Deployment(
    id: id,
    sha: sha,
    ref: 'main',
    environment: env,
    creator: 'me',
    state: state,
    source: DeploySource.local,
    createdAt: at,
    updatedAt: at,
  );
}

void main() {
  group('recipe v2', () {
    const v2 = '''
version: 2
checks:
  - name: Lint
    run: make lint
  - {name: Test, run: "make test"}
command: make deploy
environments: [staging, prod]
env: [DATABASE_URL]
publish:
  - kind: github-release
  - kind: docker
    image: ghcr.io/me/app
  - kind: npm
    package: "@me/app"
  - kind: play
    package: com.me.app
    secret: PLAY_KEY
  - kind: appstore
    bundleId: com.me.app
    secret: ASC_KEY
''';

    test('parses checks and publish targets', () {
      final r = parseDeployRecipe(v2);
      expect(r.schemaVersion, 2);
      expect(r.checks, const [
        RecipeCheck(name: 'Lint', run: 'make lint'),
        RecipeCheck(name: 'Test', run: 'make test'),
      ]);
      expect(r.publish.map((p) => p.kind), [
        PublishKind.githubRelease,
        PublishKind.docker,
        PublishKind.npm,
        PublishKind.play,
        PublishKind.appstore,
      ]);
      expect(r.publish[1].label, 'ghcr.io/me/app');
      expect(r.publish[3].secret, 'PLAY_KEY');
    });

    test('round-trips through the rendered YAML', () {
      final r = parseDeployRecipe(v2);
      final again = parseDeployRecipe(renderRecipeYaml(r));
      expect(again.toJson(), r.toJson());
    });

    test('v1 stays valid; checks and publish need version 2', () {
      final v1 = parseDeployRecipe('version: 1\ncommand: x\nenvironments: [prod]\n');
      expect(v1.schemaVersion, 1);
      expect(v1.checks, isEmpty);
      expect(
        () => parseDeployRecipe('version: 1\ncommand: x\nenvironments: [prod]\nchecks: []\n'),
        throwsA(
          isA<FormatException>().having((e) => e.message, 'm', contains('"checks" needs "version: 2"')),
        ),
      );
    });

    for (final (why, yaml, message) in [
      ('check without run', 'checks: [{name: A}]', 'checks[1]: "run"'),
      ('duplicate check', 'checks: [{name: A, run: a}, {name: A, run: b}]', 'check "A" is listed twice'),
      ('unknown check key', 'checks: [{name: A, run: a, when: x}]', 'unknown key "when"'),
      ('unknown kind', 'publish: [{kind: ftp}]', 'unknown kind "ftp"'),
      ('docker without image', 'publish: [{kind: docker}]', 'docker needs "image"'),
      ('npm without package', 'publish: [{kind: npm}]', 'npm needs "package"'),
      ('store without secret', 'publish: [{kind: appstore, bundleId: a.b}]', 'appstore needs "secret"'),
    ]) {
      test('rejects $why', () {
        expect(
          () => parseDeployRecipe('version: 2\ncommand: x\nenvironments: [prod]\n$yaml\n'),
          throwsA(isA<FormatException>().having((e) => e.message, 'm', contains(message))),
        );
      });
    }
  });

  group('board', () {
    const tags = {'aaa': 'v2.0.0'};

    test('latest version per environment, labelled by tag', () {
      final ds = [
        dep(1, 'staging', 'aaa', hoursAgo: 1),
        dep(2, 'production', 'bbbbbbbbbb', hoursAgo: 5),
        dep(3, 'staging', 'ccc', hoursAgo: 9),
      ];
      final s = latestVersion(ds, VaultEnv.staging, tags)!;
      expect((s.label, s.sha), ('v2.0.0', 'aaa'));
      final p = latestVersion(ds, VaultEnv.prod, tags)!;
      expect(p.label, 'bbbbbbb');
      expect(latestVersion(ds, VaultEnv.dev, tags), isNull);
      expect(isBehind(staging: s, prod: p), isTrue);
    });

    test('not behind when staging failed, matches prod, or is older', () {
      EnvVersion v(String sha, int hoursAgo, [DeploymentState st = DeploymentState.success]) =>
          latestVersion([dep(1, 'staging', sha, state: st, hoursAgo: hoursAgo)], VaultEnv.staging, const {})!;
      expect(isBehind(staging: v('a', 1, DeploymentState.failure), prod: v('b', 5)), isFalse);
      expect(isBehind(staging: v('a', 1), prod: v('a', 5)), isFalse);
      expect(isBehind(staging: v('a', 9), prod: v('b', 5)), isFalse);
      expect(isBehind(staging: null, prod: v('b', 5)), isFalse);
    });

    test('checks of a commit: failures win, then running; WorkPulse-only is marked', () {
      expect(checksOfCommit().state, CiState.none);
      final ours = checksOfCommit(
        statuses: [
          {'context': kChecksStatusContext, 'state': 'success'},
        ],
      );
      expect((ours.state, ours.byWorkPulse), (CiState.passed, true));
      final mixed = checksOfCommit(
        checkRuns: [
          {'name': 'build', 'status': 'completed', 'conclusion': 'success'},
          {'name': 'e2e', 'status': 'in_progress'},
        ],
        statuses: [
          {'context': kChecksStatusContext, 'state': 'success'},
        ],
      );
      expect((mixed.state, mixed.byWorkPulse), (CiState.running, false));
      final failed = checksOfCommit(
        statuses: [
          {
            'context': kChecksStatusContext,
            'state': 'failure',
            'description': checksStatusDescription(passed: false, failedCheck: 'Test', where: 'laptop'),
          },
        ],
      );
      expect((failed.state, failed.failing), (CiState.failed, 'Test'));
      expect(
        checksOfCommit(
          checkRuns: [
            {'name': 'lint', 'status': 'completed', 'conclusion': 'failure'},
          ],
        ).failing,
        'lint',
      );
    });

    test('minutes left and the default target once they run out', () {
      final m = ActionsMinutes(used: 2100, included: 2000, resetsOn: DateTime(2027));
      expect((m.left, m.exhausted, m.usedFraction), (0, true, 1.0));
      final ok = ActionsMinutes(used: 500, included: 2000, resetsOn: DateTime(2027));
      expect(ok.left, 1500);
      expect(ActionsMinutes.nextReset(DateTime(2026, 12, 17)), DateTime(2027));
      expect(
        defaultTargetWithoutMinutes(minutes: m, laptopAvailable: true, hostAvailable: true),
        DeployTarget.laptop,
      );
      expect(
        defaultTargetWithoutMinutes(minutes: m, laptopAvailable: false, hostAvailable: true),
        DeployTarget.host,
      );
      expect(defaultTargetWithoutMinutes(minutes: ok, laptopAvailable: true, hostAvailable: true), isNull);
      expect(defaultTargetWithoutMinutes(minutes: null, laptopAvailable: true, hostAvailable: true), isNull);
    });

    test('summary and the fake source', () async {
      final source = FakeReleaseBoardSource();
      final rows = [for (final p in Seed.projects) (await source.load(p)).valueOrNull!];
      final s = BoardSummary.of(rows);
      expect(s.repos, 4);
      expect(s.ready, 2);
      expect(s.failing, 1);
      final nestofar = rows.first;
      expect(nestofar.staging?.label, 'v2.8.0');
      expect(nestofar.prod?.label, 'v2.7.3');
      expect(nestofar.publish.map((p) => p.target.kind), [PublishKind.githubRelease, PublishKind.docker]);
      expect(DeploySource.parse(kHostDeploySource), DeploySource.host);
      expect(DeploySource.parse(kLocalDeploySource), DeploySource.local);
    });
  });

  group('prepare repo', () {
    const repo = RepoRef('me', 'App');

    test('a Makefile repo with a Dockerfile', () {
      final p = proposeRecipe(repo, {
        'Makefile': 'VAR := 1\nlint:\n\tx\ntest: lint\n\ty\nbuild:\n\tz\ndeploy:\n\t./d.sh\n',
        'Dockerfile': 'FROM x',
        '.env.example': 'DATABASE_URL=postgres://\nexport API_KEY=1\n# COMMENT=1\n',
      });
      expect(p.detected, ['Makefile', 'Dockerfile']);
      expect(p.recipe.checks.map((c) => c.run), ['make lint', 'make test', 'make build']);
      expect(p.recipe.command, r'make deploy ENV="$DEPLOY_ENV"');
      // App settings from .env.example are not secret names, only a note.
      expect(p.recipe.env, isEmpty);
      expect(p.notes, anyElement(contains('.env.example has 2 app settings; they were not added')));
      expect(p.recipe.publish.map((t) => t.label), ['GitHub release', 'ghcr.io/me/app']);
      expect(parseDeployRecipe(p.recipeYaml).toJson(), p.recipe.toJson());
      final wf = p.workflowYaml;
      expect(wf, contains('run: "make deploy ENV=\\"\$DEPLOY_ENV\\""'));
      expect(wf, contains("RUNS_ON_DEPLOY || '\"ubuntu-24.04\"'"));
    });

    test('a node package with pnpm and a deploy script', () {
      final p = proposeRecipe(repo, {
        'package.json': jsonEncode({
          'name': '@me/app',
          'scripts': {'lint': 'eslint', 'test': 'vitest', 'deploy': 'x'},
        }),
        'pnpm-lock.yaml': '',
      });
      expect(p.recipe.checks.map((c) => c.run), ['pnpm install --frozen-lockfile', 'pnpm lint', 'pnpm test']);
      expect(p.recipe.command, 'pnpm install --frozen-lockfile && pnpm deploy');
      expect(p.recipe.publish.last.package, '@me/app');
    });

    test('a Flutter app with an Android id; nothing to deploy is a note', () {
      final p = proposeRecipe(repo, {
        'pubspec.yaml': 'name: app\npublish_to: none\ndependencies:\n  flutter:\n    sdk: flutter\n',
        'android/app/build.gradle.kts':
            'android {\n  defaultConfig {\n    applicationId = "com.me.app"\n  }\n}\n',
      });
      expect(p.recipe.checks.map((c) => c.run), ['flutter pub get', 'flutter analyze', 'flutter test']);
      expect(p.recipe.publish.map((t) => t.kind), [PublishKind.githubRelease, PublishKind.play]);
      expect(p.recipe.publish.last.package, 'com.me.app');
      expect(p.notes, anyElement(contains('No deploy target')));
      // Never a command that runs a missing script: a stub that says what to do.
      expect(p.recipe.command, r'bash ./scripts/deploy.sh "$DEPLOY_ENV"');
      expect(p.files[kDeployScriptPath], contains('is a stub'));
      expect(p.writeWorkflow, isTrue);
      expect(parseDeployRecipe(p.recipeYaml).publish.last.secret, 'PLAY_SERVICE_ACCOUNT_JSON');
    });

    test('an existing recipe is kept and gains checks', () {
      final p = proposeRecipe(repo, {
        '.workpulse/deploy.yml': 'version: 1\ncommand: ./ship\nenvironments: [prod]\nenv: [A]\n',
        'go.mod': 'module x',
        '.github/workflows/deploy.yml': 'name: Deploy',
      });
      expect((p.hasRecipe, p.hasWorkflow), (true, true));
      expect(p.recipe.command, './ship');
      expect(p.recipe.environments, [VaultEnv.prod]);
      expect(p.recipe.checks.map((c) => c.run), ['go vet ./...', 'go test ./...', 'go build ./...']);
      expect(p.recipe.schemaVersion, 2);
    });
  });

  group('prepare repo: an SSH deploy workflow', () {
    const repo = RepoRef('alfinjiji', 'nestofar-be');
    // As in alfinjiji/nestofar-be before WorkPulse.
    const workflow = r'''
name: Deploy Backend to Production
on:
  push:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
  deploy:
    needs: test
    runs-on: ubuntu-latest
    steps:
      - name: Deploy on production server
        uses: appleboy/ssh-action@v1.0.3
        with:
          host: ${{ secrets.SSH_HOST }}
          username: ${{ secrets.SSH_USER }}
          key: ${{ secrets.SSH_PRIVATE_KEY }}
          port: ${{ secrets.SSH_PORT || 22 }}
          script: |
            set -e
            cd ~/nestofar/nestofar-be
            git reset --hard origin/main
            make deploy
''';

    test('needs only the connection secrets and runs the same server steps', () async {
      final p = proposeRecipe(repo, {
        'Makefile': 'test:\n\tx\nbuild:\n\ty\n',
        '.env.example': 'APP_KEY=\nDB_PASSWORD=\n',
        '.github/workflows/deploy-production.yml': workflow,
      });
      expect(p.detected, contains('SSH deploy in .github/workflows/deploy-production.yml'));
      expect(p.recipe.env, ['SSH_HOST', 'SSH_USER', 'SSH_PRIVATE_KEY', 'SSH_PORT']);
      expect(p.recipe.environments, [VaultEnv.prod]);
      expect(p.recipe.command, r'bash ./scripts/deploy.sh "$DEPLOY_ENV"');
      expect(p.writeWorkflow, isTrue, reason: 'deploy.yml is not the SSH workflow');

      final script = p.files[kDeployScriptPath]!;
      expect(script, contains(r'port="${SSH_PORT:-22}"'));
      expect(
        script,
        contains(
          r'"$SSH_USER@$SSH_HOST" '
          "'bash -s' <<'REMOTE'",
        ),
      );
      expect(
        script,
        contains('main() {\nset -e\ncd ~/nestofar/nestofar-be\ngit reset --hard origin/main\nmake deploy\n}'),
      );
      // It is valid bash.
      final dir = await Directory.systemTemp.createTemp('wp-prepare-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/deploy.sh')..writeAsStringSync(script);
      final check = await Process.run('bash', ['-n', file.path]);
      expect(check.exitCode, 0, reason: '${check.stderr}');
    });

    test('a deploy.yml that already deploys over SSH is kept', () {
      final p = proposeRecipe(repo, {kDeployWorkflowPath: workflow});
      expect(p.writeWorkflow, isFalse);
      expect(p.notes, anyElement(contains('already deploys over SSH; it is kept')));
    });

    test('an SSH step without secret-based connection details is ignored', () {
      final p = proposeRecipe(repo, {
        '.github/workflows/x.yml': workflow.replaceAll(r'${{ secrets.SSH_HOST }}', '1.2.3.4'),
      });
      expect(findSshDeploy({'.github/workflows/x.yml': workflow}), isNotNull);
      expect(p.recipe.env, isEmpty);
      expect(p.files[kDeployScriptPath], contains('is a stub'));
    });

    test('GitHub expressions in the server steps are a note', () {
      final p = proposeRecipe(repo, {
        '.github/workflows/x.yml': workflow.replaceAll('make deploy', r'make deploy TAG=${{ github.sha }}'),
      });
      expect(p.notes, anyElement(contains('use GitHub expressions')));
    });
  });

  group('host deploy', () {
    test('secrets go on stdin, never in the command', () {
      final cmd = hostDeployCommand(id: 'x1', script: 'echo hi', env: const {'DEPLOY_ENV': 'prod'});
      final stdin = hostDeployStdin(const {'TOKEN': "s3cr'et"}, utf8.encode('TAR'));
      expect(cmd, isNot(contains('s3cr')));
      expect(cmd, contains(r'head -c "$n" > "$d/run/secrets.sh"'));
      expect(cmd, contains("-e 'DEPLOY_ENV=prod'"));
      expect(cmd, contains('--label workpulse.deploy=1'));
      final text = utf8.decode(stdin);
      final firstLine = text.substring(0, text.indexOf('\n'));
      final file = text.substring(firstLine.length + 1, firstLine.length + 1 + int.parse(firstLine));
      expect(file, "export TOKEN='s3cr'\\''et'\n");
      expect(text.endsWith('TAR'), isTrue);
    });

    test('the container script stops at the first failing check', () {
      final s = containerScript(
        checks: const [RecipeCheck(name: 'Test', run: 'make test')],
        command: 'make deploy',
        runChecks: true,
      );
      expect(
        s,
        contains("bash -c 'make test' || { code=\$?; echo '::wp-check-failed::Test'; exit \$code; }"),
      );
      expect(s.trim().split('\n').last, "exec bash -c 'make deploy'");
      expect(
        containerScript(
          checks: const [RecipeCheck(name: 'T', run: 't')],
          command: 'd',
          runChecks: false,
        ),
        isNot(contains('::wp-check::')),
      );
      final out = readHostDeployOutput([
        '::wp-check::Lint',
        'ok',
        '::wp-check::Test',
        '::wp-check-failed::Test',
      ]);
      expect((out.failedCheck, out.deployStarted), ('Test', false));
      expect(out.passedChecks, ['Lint']);
      final ok = readHostDeployOutput(['::wp-check::Lint', '::wp-deploy::', 'done']);
      expect((ok.failedCheck, ok.deployStarted), (null, true));
      expect(ok.passedChecks, ['Lint']);
    });
  });

  group('jobs GitHub never started (billing)', () {
    Map<String, Object?> run(int id, String conclusion) => {
      'id': id,
      'name': 'job $id',
      'status': 'completed',
      'conclusion': conclusion,
    };

    test("they don't count as failures: Not run, or WorkPulse's passing checks", () {
      final refused = checksOfCommit(checkRuns: [run(1, 'failure'), run(2, 'success')], notStarted: {1});
      expect(refused.state, CiState.none);
      expect(refused.notRun, isTrue);
      final ours = checksOfCommit(
        checkRuns: [run(1, 'failure')],
        statuses: [
          {'context': kChecksStatusContext, 'state': 'success'},
        ],
        notStarted: {1},
      );
      expect(ours.state, CiState.passed);
      expect(ours.byWorkPulse, isTrue);
      expect(ours.notRun, isFalse);
      // The rest of a refused matrix, cancelled with it.
      final matrix = checksOfCommit(checkRuns: [run(1, 'failure'), run(2, 'cancelled')], notStarted: {1, 2});
      expect((matrix.state, matrix.notRun), (CiState.none, true));
      // Any other cancelled job still blocks.
      final cancelled = checksOfCommit(checkRuns: [run(1, 'failure'), run(2, 'cancelled')], notStarted: {1});
      expect((cancelled.state, cancelled.failing), (CiState.failed, 'job 2'));
      expect(
        isMatrixCancelledMessage(
          'The strategy configuration was canceled because "build.backend___backend___docke" failed',
        ),
        isTrue,
      );
      expect(isMatrixCancelledMessage('The run was canceled by @someone.'), isFalse);
      // Checks that couldn't all be read never count as passed.
      final green = checksOfCommit(checkRuns: [run(1, 'success')], incomplete: true);
      expect((green.state, green.unread), (CiState.none, true));
      final red = checksOfCommit(checkRuns: [run(1, 'failure')], incomplete: true);
      expect(red.state, CiState.failed);
      // A real failure still wins.
      final real = checksOfCommit(checkRuns: [run(1, 'failure'), run(2, 'failure')], notStarted: {1});
      expect(real.state, CiState.failed);
      expect(real.failing, 'job 2');
      expect(real.notStarted, isTrue);
      expect(checksOfCommit(checkRuns: [run(1, 'failure')]).state, CiState.failed);
      expect(
        isJobNotStartedMessage(
          'The job was not started because recent account payments have failed or your spending limit needs to be increased.',
        ),
        isTrue,
      );
    });
  });

  test('upToDate: every recipe environment runs the head commit, deployed successfully', () {
    final at = DateTime.utc(2026, 12, 22);
    Deployment dep(String env, String sha, DeploymentState state) => Deployment(
      id: sha.hashCode,
      sha: sha,
      ref: 'main',
      environment: env,
      creator: 'me',
      state: state,
      source: DeploySource.local,
      createdAt: at,
      updatedAt: at,
    );
    RepoBoardSnapshot snap(List<VaultEnv> envs, List<Deployment> deps, {String? head = 'aaa'}) =>
        RepoBoardSnapshot(
          projectId: 'p',
          repo: const RepoRef('o', 'r'),
          fetchedAt: at,
          headSha: head,
          deployments: deps,
          recipe: DeployRecipe(command: './d.sh', environments: envs),
        );
    expect(snap([VaultEnv.prod], [dep('production', 'aaa', DeploymentState.success)]).upToDate, isTrue);
    expect(snap([VaultEnv.prod], [dep('production', 'old', DeploymentState.success)]).upToDate, isFalse);
    expect(snap([VaultEnv.prod], [dep('production', 'aaa', DeploymentState.failure)]).upToDate, isFalse);
    expect(
      snap([VaultEnv.staging, VaultEnv.prod], [dep('production', 'aaa', DeploymentState.success)]).upToDate,
      isFalse,
      reason: 'staging not deployed yet',
    );
    expect(snap([VaultEnv.prod], const []).upToDate, isFalse);
    expect(
      snap([VaultEnv.prod], [dep('production', 'aaa', DeploymentState.success)], head: null).upToDate,
      isFalse,
    );
  });

  group('checksOfCommit conclusions', () {
    BoardChecks of(Object? conclusion) => checksOfCommit(
      checkRuns: [
        {'name': 'lint', 'status': 'completed', 'conclusion': 'success'},
        {'name': 'test', 'status': 'completed', 'conclusion': conclusion},
      ],
    );
    test('success, neutral and skipped pass', () {
      for (final c in ['success', 'neutral', 'skipped']) {
        expect(of(c).state, CiState.passed, reason: c);
      }
    });
    test('anything else fails, known or not', () {
      for (final c in [
        'failure',
        'timed_out',
        'cancelled',
        'action_required',
        'stale',
        'startup_failure',
        'brand_new',
        null,
        7,
      ]) {
        expect((of(c).state, of(c).failing), (CiState.failed, 'test'), reason: '$c');
      }
    });
    test('an unknown commit status fails too', () {
      final c = checksOfCommit(
        statuses: [
          {'context': 'ext', 'state': 'brand_new'},
        ],
      );
      expect((c.state, c.failing), (CiState.failed, 'ext'));
    });
  });
}
