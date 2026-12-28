import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/local_deployer.dart';
import 'package:workpulse_core/workpulse_core.dart';

const secret = 's3cr3t-value';

/// Runs commands as plain processes (stdout and stderr merged), standing in
/// for the PTY, which needs the app's native library.
class ProcessLauncher implements TerminalLauncher {
  @override
  Future<AppResult<TerminalSession>> hostShell({String? workingDirectory}) => throw UnimplementedError();

  @override
  Future<AppResult<TerminalSession>> containerShell(String containerId) => throw UnimplementedError();

  @override
  Future<AppResult<TerminalSession>> command(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String> environment = const {},
  }) async => Ok(
    _ProcessSession(
      await Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
      ),
    ),
  );
}

class _ProcessSession implements TerminalSession {
  _ProcessSession(this._p) {
    var open = 2;
    void done() {
      if (--open == 0) unawaited(_out.close());
    }

    _p.stdout.listen((b) => _out.add(Uint8List.fromList(b)), onDone: done);
    _p.stderr.listen((b) => _out.add(Uint8List.fromList(b)), onDone: done);
  }

  final Process _p;
  final _out = StreamController<Uint8List>();

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _p.exitCode;

  @override
  void write(Uint8List input) {}

  @override
  void resize(int cols, int rows) {}

  @override
  Future<void> close() async => _p.kill();
}

/// Records GitHub requests and answers the deployments API.
class FakeGitHub {
  final requests = <(String, String, Map<String, Object?>)>[];
  var nextId = 501;

  /// The sha GitHub resolves the ref to (null: the one asked for in the payload).
  String? sha;

  late final client = GitHubClient(
    http: MockClient((req) async {
      final body = req.body.isEmpty ? <String, Object?>{} : jsonDecode(req.body) as Map<String, Object?>;
      requests.add((req.method, req.url.path, body));
      if (req.url.path.endsWith('/deployments')) {
        final payload = body['payload']! as Map<String, Object?>;
        return http.Response(jsonEncode({'id': nextId++, 'sha': sha ?? payload['sha']}), 201);
      }
      return http.Response('{"state":"${body['state']}"}', 201);
    }),
    token: () async => 'test-token',
  );

  List<String> get states => [
    for (final (_, path, body) in requests)
      if (path.endsWith('/statuses')) body['state']! as String,
  ];
}

Future<String> git(List<String> args, String dir) async {
  final r = await Process.run('git', args, workingDirectory: dir);
  if (r.exitCode != 0) throw StateError('git ${args.join(' ')}: ${r.stderr}');
  return (r.stdout as String).trim();
}

void main() {
  late Directory tmp;
  late String clone;
  late AppDatabase db;
  late FakeVaultRepo vault;
  late FakeGitHub gh;
  late FakeDeploySecretBindingStore bindings;
  late Directory worktrees;
  const project = PipelineProject(projectId: 'sandbox', repo: RepoRef('o', 'sandbox'), enabled: true);

  // The recipe prints its environment (the secret too: it must come out masked).
  const recipe = r'''
version: 1
command: echo "env=$DEPLOY_ENV ref=$DEPLOY_REF key=$API_KEY"; exec ./step.sh
environments: [staging]
env: [API_KEY]
''';

  GitLocalDeployer deployer({String path = '', DateTime Function()? clock, ServerRepo? servers}) =>
      GitLocalDeployer(
        client: gh.client,
        db: db,
        vault: vault,
        bindings: bindings,
        servers: servers,
        terminals: ProcessLauncher(),
        project: (id) async => Project(id: id, name: id, localPath: path.isEmpty ? clone : path),
        tempRoot: worktrees,
        clock: clock,
      );

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('wp-local-deploy-');
    final origin = '${tmp.path}/origin.git';
    await Directory(origin).create();
    await git(['init', '--bare', '-q', '-b', 'main'], origin);
    final seed = '${tmp.path}/seed';
    await Directory('$seed/.workpulse').create(recursive: true);
    await git(['init', '-q', '-b', 'main'], seed);
    await File('$seed/.workpulse/deploy.yml').writeAsString(recipe);
    await File('$seed/step.sh')
        .writeAsString('#!/bin/bash\necho "step in \$(basename "\$PWD" | cut -c1-17)"\n');
    await Process.run('chmod', ['+x', '$seed/step.sh']);
    for (final c in [
      ['add', '.'],
      ['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qm', 'recipe'],
      ['remote', 'add', 'origin', origin],
      ['push', '-q', 'origin', 'main'],
    ]) {
      await git(c, seed);
    }
    clone = '${tmp.path}/clone';
    await Process.run('git', ['clone', '-q', origin, clone]);
  });
  tearDownAll(() => tmp.delete(recursive: true));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    vault = FakeVaultRepo();
    await vault.unlock('correct horse');
    final entry = (await vault.add(
      'sandbox',
      const NewSecret(env: VaultEnv.staging, label: 'API key', kind: SecretKind.apiKey, secret: secret),
    )).valueOrNull!;
    bindings = FakeDeploySecretBindingStore([
      DeploySecretBinding(
        projectId: 'sandbox',
        environment: VaultEnv.staging,
        envVar: 'API_KEY',
        vaultEntryId: entry.id,
      ),
    ]);
    gh = FakeGitHub();
    worktrees = await tmp.createTemp('wt-');
  });
  tearDown(() => db.close());

  Future<List<LocalDeployRunRow>> rows() => db.select(db.localDeployRuns).get();

  test('plans from the recipe at the ref, not the working copy', () async {
    // An uncommitted edit in the clone doesn't count.
    final file = File('$clone/.workpulse/deploy.yml');
    await file.writeAsString('version: 1\ncommand: rm -rf /\nenvironments: [prod]\n');
    addTearDown(() => git(['checkout', '--', '.'], clone));
    final plan = (await deployer().plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
    expect(plan.sha, await git(['rev-parse', 'origin/main'], clone));
    expect(plan.recipe.environments, [VaultEnv.staging]);
    expect(plan.bindings.keys, ['API_KEY']);
    expect(plan.canStart, isTrue);

    expect(
      (await deployer().plan(project, VaultEnv.prod, ref: 'main')).errorOrNull?.message,
      contains("doesn't allow prod"),
    );
    expect(
      (await deployer().plan(project, VaultEnv.staging, ref: 'nope')).errorOrNull,
      isA<NotFoundFailure>(),
    );
    expect((await deployer().plan(project, VaultEnv.staging, ref: '--upload-pack=x')).isErr, isTrue);
    expect(
      (await deployer(path: '${tmp.path}/missing').plan(project, VaultEnv.staging, ref: 'main')).errorOrNull,
      isA<NotFoundFailure>(),
    );
  });

  test('deploys what origin has, never a stale local branch; an unreachable origin is refused', () async {
    // A clone whose main is behind origin and checked out on another branch.
    final behind = '${tmp.path}/behind';
    await Process.run('git', ['clone', '-q', '${tmp.path}/origin.git', behind]);
    final seed = '${tmp.path}/seed';
    await File('$seed/new.txt').writeAsString('new');
    await git(['add', '.'], seed);
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qm', 'newer'], seed);
    await git(['push', '-q', 'origin', 'main'], seed);
    addTearDown(() async {
      await git(['reset', '-q', '--hard', 'HEAD~1'], seed);
      await git(['push', '-q', '-f', 'origin', 'main'], seed);
    });
    final newest = await git(['rev-parse', 'HEAD'], seed);
    await git(['checkout', '-q', '-b', 'feature'], behind);
    expect(await git(['rev-parse', 'main'], behind), isNot(newest));

    final plan = (await deployer(path: behind).plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
    expect(plan.sha, newest, reason: 'fetched from origin');
    expect(await git(['branch', '--show-current'], behind), 'feature', reason: 'the checkout is untouched');

    // A branch only this clone has.
    expect(
      (await deployer(path: behind).plan(project, VaultEnv.staging, ref: 'feature')).errorOrNull?.message,
      "feature isn't on origin: push it first, or pick another branch, tag or commit",
    );

    // Origin can't be reached: main is refused; an exact commit still deploys.
    await git(['remote', 'set-url', 'origin', '${tmp.path}/gone.git'], behind);
    final offline = await deployer(path: behind).plan(project, VaultEnv.staging, ref: 'main');
    expect(offline.errorOrNull?.message, startsWith("Couldn't fetch main from origin ("));
    expect(offline.errorOrNull?.message, contains('the local copy isn\'t deployed'));
    final local = await git(['rev-parse', 'main'], behind);
    expect(
      (await deployer(path: behind).plan(project, VaultEnv.staging, ref: local)).valueOrNull?.sha,
      local,
    );
  });

  test('a recipe that runs a script missing from the repo is refused up front', () async {
    await git(['checkout', '-q', '-b', 'no-script'], clone);
    await File('$clone/.workpulse/deploy.yml')
        .writeAsString('version: 2\ncommand: ./scripts/deploy.sh "\$DEPLOY_ENV"\nenvironments: [staging]\n');
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', 'placeholder command'], clone);
    await git(['push', '-q', 'origin', 'no-script'], clone);
    await git(['checkout', '-q', 'main'], clone);
    addTearDown(() async {
      await git(['push', '-q', 'origin', '--delete', 'no-script'], clone);
      await git(['branch', '-q', '-D', 'no-script'], clone);
    });

    final f = (await deployer().plan(project, VaultEnv.staging, ref: 'no-script')).errorOrNull;
    expect(f, isA<NotFoundFailure>());
    expect(
      f!.message,
      contains('The recipe runs ./scripts/deploy.sh, which is not in the repo at no-script'),
    );
    // A script that is there (main's ./step.sh) plans fine.
    expect((await deployer().plan(project, VaultEnv.staging, ref: 'main')).isOk, isTrue);
  });

  test('a host bound to the SSH key entry is refused before anything starts', () async {
    await git(['checkout', '-q', '-b', 'host-check'], clone);
    await File('$clone/.workpulse/deploy.yml')
        .writeAsString('version: 2\ncommand: echo hi\nenvironments: [staging]\nenv: [DEPLOY_HOST]\n');
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', 'host'], clone);
    await git(['push', '-q', 'origin', 'host-check'], clone);
    await git(['checkout', '-q', 'main'], clone);
    addTearDown(() async {
      await git(['push', '-q', 'origin', '--delete', 'host-check'], clone);
      await git(['branch', '-q', '-D', 'host-check'], clone);
    });
    final key = (await vault.add(
      'sandbox',
      const NewSecret(
        env: VaultEnv.staging,
        label: 'server key',
        kind: SecretKind.sshKey,
        secret: '-----BEGIN OPENSSH PRIVATE KEY-----\nabc\ndef\n-----END OPENSSH PRIVATE KEY-----\n',
      ),
    )).valueOrNull!;
    await bindings.bind(
      DeploySecretBinding(
        projectId: 'sandbox',
        environment: VaultEnv.staging,
        envVar: 'DEPLOY_HOST',
        vaultEntryId: key.id,
      ),
    );
    final plan = (await deployer().plan(project, VaultEnv.staging, ref: 'host-check')).valueOrNull!;
    final f = (await deployer().run(plan)).errorOrNull;
    expect(
      f!.message,
      startsWith('DEPLOY_HOST is bound to an SSH private key, not a host name or IP address.'),
    );
    expect(f.message, isNot(contains('abc')), reason: 'never the value');
    expect(gh.requests, isEmpty, reason: 'nothing recorded on GitHub');
    expect(await rows(), isEmpty);
  });

  test('a missing binding or a locked vault blocks the start with a clear message', () async {
    final bound = bindings;
    bindings = FakeDeploySecretBindingStore(const []);
    final unbound = (await deployer().plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
    expect(unbound.missingBindings, ['API_KEY']);
    final f = (await deployer().run(unbound)).errorOrNull;
    expect(f, isA<VaultFailure>());
    expect(f!.message, contains('Nothing is bound to API_KEY for staging'));

    bindings = bound;
    vault.lock();
    final locked = (await deployer().plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
    expect(locked.blocker, 'Unlock the vault to deploy from this machine');
    expect((await deployer().run(locked)).errorOrNull, isA<VaultFailure>());
    expect(gh.requests, isEmpty, reason: 'nothing recorded on GitHub');
    expect(await rows(), isEmpty);
  });

  test('success: recorded on GitHub, secrets injected but masked, worktree removed', () async {
    final d = deployer();
    final plan = (await d.plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
    final run = (await d.run(plan)).valueOrNull!;
    expect((await d.run(plan)).errorOrNull, isA<ConflictFailure>(), reason: 'one at a time');
    final lines = await run.output.toList();
    expect(await run.exitCode, 0);

    final out = lines.join('\n');
    expect(out, contains('env=staging ref=main key=***'));
    expect(out, contains('step in workpulse-deploy-'), reason: 'runs from the worktree root');
    expect(out, isNot(contains(secret)));
    expect(lines.last, 'Deploy succeeded.');

    final (method, path, body) = gh.requests.first;
    expect((method, path), ('POST', '/repos/o/sandbox/deployments'));
    expect(body['environment'], 'staging');
    expect(body['ref'], 'main');
    expect(body['auto_merge'], false);
    expect(body['required_contexts'], isEmpty);
    expect((body['payload']! as Map)['source'], 'workpulse-local');
    expect(gh.requests.map((r) => r.$2), everyElement(startsWith('/repos/o/sandbox/deployments')));
    expect(gh.states, ['in_progress', 'success']);
    expect(jsonEncode([for (final r in gh.requests) r.$3]), isNot(contains(secret)));

    final row = (await rows()).single;
    expect(row.status, 'success');
    expect(row.exitCode, 0);
    expect(row.githubDeploymentId, 501);
    expect(row.sha, plan.sha);
    expect(row.finishedAt, isNotNull);
    expect(row.toString(), isNot(contains(secret)));
    expect(Directory(row.worktreePath!).existsSync(), isFalse);
    expect(await git(['worktree', 'list'], clone), isNot(contains('workpulse-deploy-')));
    // Done, so the project can deploy again.
    expect((await d.run(plan)).isOk, isTrue);
  });

  group('server profile bindings', () {
    late FakeServerRepo servers;
    late String keyEntry;

    setUp(() async {
      servers = FakeServerRepo();
      keyEntry = (await vault.add(
        'sandbox',
        const NewSecret(env: VaultEnv.staging, label: 'SSH key', kind: SecretKind.sshKey, secret: secret),
      )).valueOrNull!.id;
      await servers.save(
        ServerProfile(
          id: 'sandbox-box',
          projectId: 'sandbox',
          name: 'box',
          env: VaultEnv.staging,
          host: 'box.example.com',
          user: 'deploy',
          authKind: SshAuthKind.key,
          vaultRef: keyEntry,
        ),
      );
      await servers.save(
        const ServerProfile(
          id: 'sandbox-pw',
          projectId: 'sandbox',
          name: 'pw-box',
          env: VaultEnv.staging,
          host: 'pw.example.com',
          user: 'root',
          authKind: SshAuthKind.password,
          vaultRef: 'pw-entry',
        ),
      );
    });

    Future<AppResult<LocalDeployRun>> runWith(String serverId, ServerSecretField field) async {
      await bindings.bind(
        DeploySecretBinding.server(
          projectId: 'sandbox',
          environment: VaultEnv.staging,
          envVar: 'API_KEY',
          serverId: serverId,
          field: field,
        ),
      );
      final d = deployer(servers: servers);
      final plan = (await d.plan(project, VaultEnv.staging, ref: 'main')).valueOrNull!;
      expect(plan.canStart, isTrue);
      return d.run(plan);
    }

    test("the SSH key comes from the server's vault entry, masked", () async {
      final run = (await runWith('sandbox-box', ServerSecretField.key)).valueOrNull!;
      final out = (await run.output.toList()).join('\n');
      expect(await run.exitCode, 0);
      expect(out, contains('key=***'));
      expect(out, isNot(contains(secret)));
    });

    test('host, user and port come from the profile itself', () async {
      final run = (await runWith('sandbox-box', ServerSecretField.host)).valueOrNull!;
      await run.output.toList();
      expect(await run.exitCode, 0);
    });

    test('a deleted server or a password login refuses to start', () async {
      final gone = (await runWith('nope', ServerSecretField.host)).errorOrNull;
      expect(gone, isA<VaultFailure>());
      expect(gone!.message, contains('deleted'));
      final pw = (await runWith('sandbox-pw', ServerSecretField.key)).errorOrNull;
      expect(pw!.message, contains('signs in with a password'));
      expect(gh.requests, isEmpty, reason: 'nothing recorded on GitHub');
    });
  });

  test('failure: a non-zero exit sets the failure status', () async {
    await File('$clone/step.sh').writeAsString('#!/bin/bash\necho "token=$secret"\nexit 7\n');
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', 'fail'], clone);
    await git(['push', '-q', 'origin', 'HEAD:wp-fail'], clone);
    addTearDown(() => git(['reset', '-q', '--hard', 'origin/main'], clone));
    final d = deployer();
    final plan = (await d.plan(project, VaultEnv.staging, ref: 'wp-fail')).valueOrNull!;
    final run = (await d.run(plan)).valueOrNull!;
    final lines = await run.output.toList();
    expect(await run.exitCode, 7);
    expect(lines, contains('token=***'));
    expect(lines.last, 'Deploy failed (exit code 7).');
    expect(gh.states, ['in_progress', 'failure']);
    final row = (await rows()).single;
    expect((row.status, row.exitCode, row.ref), ('failed', 7, 'wp-fail'));
    expect(Directory(row.worktreePath!).existsSync(), isFalse);
  });

  test('checks run first without secrets; a failing one stops the deploy', () async {
    Future<void> recipeWith(String branch, String test) async {
      await File('$clone/.workpulse/deploy.yml').writeAsString('''
version: 2
checks:
  - name: Lint
    run: echo "lint key=[\$API_KEY] ci=\$CI"
  - name: Test
    run: $test
command: echo deployed
environments: [staging]
env: [API_KEY]
''');
      await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', branch], clone);
      await git(['push', '-q', 'origin', 'HEAD:$branch'], clone);
    }

    addTearDown(() => git(['reset', '-q', '--hard', 'origin/main'], clone));
    await recipeWith('wp-checks-fail', 'exit 3');
    final d = deployer();
    final plan = (await d.plan(project, VaultEnv.staging, ref: 'wp-checks-fail')).valueOrNull!;
    final run = (await d.run(plan)).valueOrNull!;
    expect(run.deploymentId, isNull, reason: 'created only after the checks pass');
    final lines = await run.output.toList();
    expect(await run.exitCode, isNot(0));
    final out = lines.join('\n');
    expect(out, contains('lint key=[] ci=true'), reason: 'checks never see the secrets');
    expect(out, contains('✓ Lint passed'));
    expect(out, contains('✗ Test failed (exit code 3)'));
    expect(out, isNot(contains('deployed')));
    final commitStatuses = [
      for (final (m, path, body) in gh.requests)
        if (m == 'POST' && path == '/repos/o/sandbox/statuses/${plan.sha}') body,
    ];
    expect(commitStatuses.map((b) => b['state']), ['pending', 'failure']);
    expect(commitStatuses.map((b) => b['context']), everyElement(kChecksStatusContext));
    expect(gh.requests.where((r) => r.$2 == '/repos/o/sandbox/deployments'), isEmpty);

    gh.requests.clear();
    await recipeWith('wp-checks-ok', 'exit 0');
    final okR = await d.plan(project, VaultEnv.staging, ref: 'wp-checks-ok');
    expect(okR.errorOrNull, isNull);
    final ok = okR.valueOrNull!;
    final okRun = (await d.run(ok)).valueOrNull!;
    final okLines = await okRun.output.toList();
    expect(await okRun.exitCode, 0);
    expect(okLines, contains('deployed'));
    final states = [
      for (final (_, path, body) in gh.requests)
        if (path == '/repos/o/sandbox/statuses/${ok.sha}') body['state'],
    ];
    expect(states, ['pending', 'success']);
    expect(gh.states, ['in_progress', 'success'], reason: 'the deployment, after the checks');

    // Skipped when GitHub CI already passed the commit.
    gh.requests.clear();
    final skipped = (await d.run(ok, runChecks: false)).valueOrNull!;
    final skippedOut = (await skipped.output.toList()).join('\n');
    expect(await skipped.exitCode, 0);
    expect(skippedOut, isNot(contains('Lint')));
  });

  test('cancel stops the command and records a failure', () async {
    await File('$clone/step.sh').writeAsString('#!/bin/bash\necho started\nexec sleep 30\n');
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', 'slow'], clone);
    await git(['push', '-q', 'origin', 'HEAD:wp-slow'], clone);
    addTearDown(() => git(['reset', '-q', '--hard', 'origin/main'], clone));
    final d = deployer();
    final plan = (await d.plan(project, VaultEnv.staging, ref: 'wp-slow')).valueOrNull!;
    final run = (await d.run(plan)).valueOrNull!;
    final lines = <String>[];
    final started = Completer<void>();
    run.output.listen((l) {
      lines.add(l);
      if (l == 'started' && !started.isCompleted) started.complete();
    });
    await started.future;
    await run.cancel();
    expect(await run.exitCode, isNot(0));
    expect(lines.last, 'Deploy cancelled.');
    expect(gh.states.last, 'failure');
    expect((await rows()).single.status, 'cancelled');
  });

  test('startup marks deploys left running as failed, on GitHub too, and keeps 100 per project', () async {
    final t0 = DateTime.utc(2026, 12, 1);
    final wt = await worktrees.createTemp('workpulse-deploy-stale');
    await db
        .into(db.localDeployRuns)
        .insert(
          LocalDeployRunsCompanion.insert(
            id: 'stale',
            projectId: 'sandbox',
            repo: 'o/sandbox',
            environment: 'staging',
            ref: 'main',
            sha: 'abc',
            githubDeploymentId: const Value(77),
            status: 'running',
            worktreePath: Value(wt.path),
            startedAt: t0.add(const Duration(days: 1)),
          ),
        );
    for (var i = 0; i < 105; i++) {
      await db
          .into(db.localDeployRuns)
          .insert(
            LocalDeployRunsCompanion.insert(
              id: 'old$i',
              projectId: 'sandbox',
              repo: 'o/sandbox',
              environment: 'staging',
              ref: 'main',
              sha: 'abc',
              status: 'success',
              startedAt: t0.add(Duration(minutes: i)),
            ),
          );
    }
    final recorded = <String>[];
    await GitLocalDeployer(
      client: gh.client,
      db: db,
      vault: vault,
      bindings: bindings,
      terminals: ProcessLauncher(),
      project: (id) async => Project(id: id, name: id, localPath: clone),
      tempRoot: worktrees,
      onRecorded: recorded.add,
    ).recover();

    final all = await rows();
    final stale = all.firstWhere((r) => r.id == 'stale');
    expect(stale.status, 'failed');
    expect(stale.finishedAt, isNotNull);
    expect(gh.requests.single.$2, '/repos/o/sandbox/deployments/77/statuses');
    expect(gh.requests.single.$3['state'], 'failure');
    expect(recorded, ['sandbox']);
    expect(wt.existsSync(), isFalse);
    expect(all, hasLength(kKeepLocalDeployRuns));
    expect(all.any((r) => r.id == 'old0'), isFalse, reason: 'oldest dropped');
  });

  test('prod with checks to run but none in the recipe at the commit is refused', () async {
    await git(['checkout', '-q', '-b', 'no-checks'], clone);
    await File('$clone/.workpulse/deploy.yml')
        .writeAsString('version: 2\nchecks: []\ncommand: echo deployed\nenvironments: [prod]\n');
    await git(['-c', 'user.name=t', '-c', 'user.email=t@e', 'commit', '-qam', 'no checks'], clone);
    await git(['push', '-q', 'origin', 'no-checks'], clone);
    await git(['checkout', '-q', 'main'], clone);
    addTearDown(() async {
      await git(['push', '-q', 'origin', '--delete', 'no-checks'], clone);
      await git(['branch', '-q', '-D', 'no-checks'], clone);
    });
    final d = deployer();
    final plan = (await d.plan(project, VaultEnv.prod, ref: 'no-checks')).valueOrNull!;
    expect((await d.run(plan)).errorOrNull?.message, contains('has no checks'));
    expect(gh.requests, isEmpty, reason: 'nothing recorded on GitHub');
    expect(await rows(), isEmpty);

    // A plan made from another recipe (with checks): the one at the commit
    // is read again and decides.
    final stale = LocalDeployPlan.of(
      projectId: plan.projectId,
      repo: plan.repo,
      localPath: plan.localPath,
      environment: VaultEnv.prod,
      ref: plan.ref,
      sha: plan.sha,
      recipe: parseDeployRecipe(
        'version: 2\nchecks:\n  - name: Test\n    run: "true"\ncommand: echo deployed\nenvironments: [prod]\n',
      ),
      bindings: const [],
      vaultUnlocked: true,
    );
    expect((await d.run(stale)).errorOrNull?.message, contains('has no checks'));
    expect(gh.requests, isEmpty);
    expect(worktrees.listSync(), isEmpty, reason: 'the checkout is removed');

    // GitHub's checks passed: there is nothing left to verify.
    final run = (await d.run(plan, runChecks: false)).valueOrNull!;
    expect(await run.exitCode, 0);
  });
}
