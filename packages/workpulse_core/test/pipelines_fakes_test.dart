import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  group('Seed (pipelines)', () {
    test('three pipeline projects, one per seeded project', () {
      expect(Seed.pipelineProjects, hasLength(3));
      for (final p in Seed.pipelineProjects) {
        expect(Seed.projectById(p.projectId), isNotNull, reason: p.projectId);
      }
      expect(Seed.pipelineProjects.map((p) => p.hostMode).toSet(), {
        HostMode.pool,
        HostMode.pinned,
        HostMode.hostedOnly,
      });
    });

    test('runs cover every run status', () {
      final statuses = {
        for (final p in Seed.pipelineProjects) ...Seed.runs(p.projectId).map((r) => r.status),
      };
      expect(statuses, RunStatus.values.where((s) => s != RunStatus.unknown).toSet());
      expect(Seed.runs('nope'), isEmpty);
    });

    test('two hosts: home healthy with a queue, office offline', () {
      final now = DateTime.now();
      final hosts = Seed.runnerHosts();
      expect(hosts, hasLength(2));
      final home = hosts.firstWhere((h) => h.id == 'home');
      expect(home.health(now), HostHealth.online);
      expect(home.status!.queuedJobs, isNotEmpty);
      final office = hosts.firstWhere((h) => h.id == 'office');
      expect(office.health(now), HostHealth.offline);
    });
  });

  group('FakeCiProvider', () {
    test('lists runs, jobs and deployments', () async {
      final ci = FakeCiProvider();
      final runs = await ci.watchRuns('nestofar').first;
      expect(runs, isNotEmpty);
      final jobs = (await ci.jobs('nestofar', runs.first.id)).valueOrNull!;
      expect(jobs.single.runId, runs.first.id);
      expect((await ci.jobs('nestofar', 1)).errorOrNull, isA<NotFoundFailure>());
      expect(await ci.watchDeployments('nestofar').first, isNotEmpty);
      expect((await ci.refresh('nestofar')).isOk, isTrue);
    });

    test('cancels an active run, re-runs a finished one', () async {
      final ci = FakeCiProvider();
      final runs = await ci.watchRuns('nestofar').first;
      final active = runs.firstWhere((r) => r.isActive);
      final failed = runs.firstWhere((r) => r.conclusion == RunConclusion.failure);
      final passed = runs.firstWhere((r) => r.conclusion == RunConclusion.success);

      expect((await ci.cancel('nestofar', active.id)).isOk, isTrue);
      var now = await ci.watchRuns('nestofar').first;
      expect(now.firstWhere((r) => r.id == active.id).conclusion, RunConclusion.cancelled);
      expect((await ci.cancel('nestofar', active.id)).errorOrNull, isA<ConflictFailure>());

      expect((await ci.rerun('nestofar', passed.id, failedOnly: true)).errorOrNull, isA<ConflictFailure>());
      expect((await ci.rerun('nestofar', failed.id, failedOnly: true)).isOk, isTrue);
      now = await ci.watchRuns('nestofar').first;
      final rerun = now.firstWhere((r) => r.id == failed.id);
      expect(rerun.status, RunStatus.queued);
      expect(rerun.conclusion, isNull);
      expect((await ci.rerun('nestofar', failed.id)).errorOrNull, isA<ConflictFailure>());
    });

    test('dispatchDeploy queues a run and a deployment', () async {
      final ci = FakeCiProvider();
      expect((await ci.dispatchDeploy('core-be', VaultEnv.prod, ref: 'main', sha: 'a' * 40)).isOk, isTrue);
      final run = (await ci.watchRuns('core-be').first).first;
      expect((run.name, run.status, run.event), ('Deploy', RunStatus.queued, 'workflow_dispatch'));
      final d = (await ci.watchDeployments('core-be').first).first;
      expect((d.environment, d.state, d.vaultEnv), ('production', DeploymentState.queued, VaultEnv.prod));
      ci.failWrites = true;
      expect(
        (await ci.dispatchDeploy('core-be', VaultEnv.prod, ref: 'main', sha: 'a' * 40)).errorOrNull,
        isA<NetworkFailure>(),
      );
    });

    test('hosted dispatch, laptop refused, ref heads and re-run on hosted', () async {
      final ci = FakeCiProvider();
      expect(
        (await ci.dispatchDeploy('nestofar', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted)).isOk,
        isTrue,
      );
      expect((await ci.watchDeployments('nestofar').first).first.source, DeploySource.hosted);
      expect(
        (await ci.dispatchDeploy(
          'nestofar',
          VaultEnv.staging,
          ref: 'main',
          runOn: DeployTarget.laptop,
        )).isErr,
        isTrue,
      );
      expect((await ci.defaultBranch('nestofar')).valueOrNull, 'main');
      expect((await ci.refHead('nestofar', 'nope')).errorOrNull, isA<NotFoundFailure>());
      final head = (await ci.refHead('nestofar', 'fix/61-upload-retry')).valueOrNull!;
      expect(head.ci, CiState.failed);
      expect(head.shortSha, hasLength(7));
      final queued = (await ci.watchRuns('nestofar').first).firstWhere(
        (r) => r.name == 'CI' && r.status == RunStatus.queued,
      );
      expect((await ci.rerunOnHosted('nestofar', queued.id)).isOk, isTrue);
    });
  });

  group('CiState.of', () {
    WorkflowRun run(RunStatus s, [RunConclusion? c]) => WorkflowRun(
      id: 1,
      name: 'CI',
      runNumber: 1,
      headBranch: 'main',
      headSha: 'a',
      event: 'push',
      actor: 'a',
      status: s,
      conclusion: c,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      htmlUrl: Uri(),
    );
    test('failed beats running beats passed; none without runs', () {
      expect(CiState.of([]), CiState.none);
      expect(CiState.of([run(RunStatus.completed, RunConclusion.success)]), CiState.passed);
      expect(
        CiState.of([run(RunStatus.inProgress), run(RunStatus.completed, RunConclusion.success)]),
        CiState.running,
      );
      expect(
        CiState.of([run(RunStatus.inProgress), run(RunStatus.completed, RunConclusion.failure)]),
        CiState.failed,
      );
    });
    test('only success, neutral and skipped pass', () {
      for (final c in RunConclusion.values) {
        final good = const {RunConclusion.success, RunConclusion.neutral, RunConclusion.skipped}.contains(c);
        expect(
          CiState.of([run(RunStatus.completed, RunConclusion.success), run(RunStatus.completed, c)]),
          good ? CiState.passed : CiState.failed,
          reason: c.name,
        );
      }
      expect(CiState.of([run(RunStatus.completed)]), CiState.failed, reason: 'no conclusion');
    });
  });

  group('FakeRunnerHostRepo', () {
    test('refresh freshens reachable hosts only', () async {
      final old = DateTime.now().subtract(const Duration(hours: 1));
      final repo = FakeRunnerHostRepo(
        hosts: [for (final h in Seed.runnerHosts()) h.copyWith(status: h.status!.copyWith(updatedAt: old))],
      );
      expect((await repo.watchHosts().first).every((h) => !h.isOnline(DateTime.now())), isTrue);
      expect((await repo.refresh()).isOk, isTrue);
      final hosts = await repo.watchHosts().first;
      expect(hosts.firstWhere((h) => h.id == 'home').isOnline(DateTime.now()), isTrue);
      expect(hosts.firstWhere((h) => h.id == 'office').isOnline(DateTime.now()), isFalse);
    });

    test('probe, add (one host per server) and remove', () async {
      final repo = FakeRunnerHostRepo(hosts: const []);
      final probe = (await repo.probe('srv')).valueOrNull!;
      expect(probe.suggestedSlots, 3);
      repo.probes['down'] = const Err(SshFailure('No route to host'));
      expect((await repo.probe('down')).errorOrNull?.message, 'No route to host');

      final host = (await repo.add(serverId: 'srv', name: ' Home ', probe: probe)).valueOrNull!;
      expect(host.name, 'Home');
      expect(host.probe, probe);
      expect((await repo.add(serverId: 'srv', name: 'Again')).isOk, isFalse);
      expect((await repo.add(serverId: 'other', name: ' ')).isOk, isFalse);
      expect(await repo.watchHosts().first, [host]);

      expect((await repo.remove(host.id)).isOk, isTrue);
      expect(await repo.watchHosts().first, isEmpty);
      expect((await repo.remove(host.id)).errorOrNull, isA<NotFoundFailure>());
    });

    test('a host flagged offline is offline even with a fresh status', () {
      final home = Seed.runnerHosts().first;
      final now = home.status!.updatedAt;
      expect(home.health(now), HostHealth.online);
      expect(home.copyWith(offline: true).health(now), HostHealth.offline);
    });
  });

  group('FakePipelineProjectStore', () {
    test('saves, replaces and deletes', () async {
      final store = FakePipelineProjectStore();
      final p = Seed.pipelineProjects.first;
      expect((await store.save(p.copyWith(maxParallel: 4))).isOk, isTrue);
      var list = await store.watch().first;
      expect(list, hasLength(3));
      expect(list.firstWhere((x) => x.projectId == p.projectId).maxParallel, 4);

      const amip = PipelineProject(projectId: 'amip', repo: RepoRef('alfinjiji', 'amip'));
      expect((await store.save(amip)).isOk, isTrue);
      expect(await store.watch().first, hasLength(4));
      expect((await store.save(amip.copyWith(maxParallel: 0))).errorOrNull, isA<UnknownFailure>());

      expect((await store.delete('amip')).isOk, isTrue);
      list = await store.watch().first;
      expect(list.map((x) => x.projectId), isNot(contains('amip')));
      expect((await store.delete('amip')).errorOrNull, isA<NotFoundFailure>());
    });
  });

  group('FakeLocalDeployer', () {
    final nestofar = Seed.pipelineProjects.firstWhere((p) => p.projectId == 'nestofar');

    test('plans from the recipe, bindings and vault, and runs only a ready plan', () async {
      final vault = FakeVaultRepo();
      final deployer = FakeLocalDeployer(vault: vault);
      final staging = (await deployer.plan(nestofar, VaultEnv.staging, ref: 'main')).valueOrNull!;
      expect(staging.missingBindings, ['DATABASE_URL', 'STRIPE_SECRET_KEY', 'SSH_DEPLOY_KEY']);
      expect(staging.canStart, isFalse);
      expect((await deployer.run(staging)).errorOrNull, isA<VaultFailure>());

      final prod = (await deployer.plan(nestofar, VaultEnv.prod, ref: 'main')).valueOrNull!;
      expect(prod.missingBindings, ['SSH_DEPLOY_KEY']);
      expect(
        (await deployer.plan(nestofar, VaultEnv.prod, ref: 'missing')).errorOrNull,
        isA<NotFoundFailure>(),
      );
    });

    test('runs a deploy, refuses a second one and can be cancelled', () async {
      final deployer = FakeLocalDeployer(
        latency: const Duration(milliseconds: 50),
        recipes: const {'nestofar': 'version: 1\ncommand: ./deploy.sh\nenvironments: [staging]\n'},
      );
      final plan = (await deployer.plan(nestofar, VaultEnv.staging, ref: 'main')).valueOrNull!;
      expect(plan.canStart, isTrue);
      final first = (await deployer.run(plan)).valueOrNull!;
      expect((await deployer.run(plan)).errorOrNull, isA<ConflictFailure>());
      await first.cancel();
      expect(await first.exitCode, 130);
      final lines = await first.output.toList();
      expect(lines, contains(r'$ ./deploy.sh'));
      expect(lines.last, 'Cancelled.');
      await Future<void>.delayed(Duration.zero);
      expect((await deployer.run(plan)).isOk, isTrue);
    });

    test('a failing command exits non-zero', () async {
      final deployer = FakeLocalDeployer(
        recipes: const {'nestofar': 'version: 1\ncommand: ./deploy.sh\nenvironments: [staging]\n'},
      )..exitCode = 1;
      final plan = (await deployer.plan(nestofar, VaultEnv.staging, ref: 'main')).valueOrNull!;
      final run = (await deployer.run(plan)).valueOrNull!;
      expect(await run.exitCode, 1);
      expect((await run.output.toList()).last, 'Failed.');
    });
  });

  group('LocalDeployPlan', () {
    const recipe = DeployRecipe(
      command: 'make deploy',
      environments: [VaultEnv.staging],
      env: ['A_KEY', 'B_KEY'],
    );
    LocalDeployPlan plan({
      VaultEnv env = VaultEnv.staging,
      bool unlocked = true,
      List<DeploySecretBinding>? b,
    }) => LocalDeployPlan.of(
      projectId: 'p',
      repo: const RepoRef('o', 'r'),
      localPath: '~/p',
      environment: env,
      ref: 'main',
      sha: 'abc1234def',
      recipe: recipe,
      bindings:
          b ??
          const [
            DeploySecretBinding(
              projectId: 'p',
              environment: VaultEnv.staging,
              envVar: 'A_KEY',
              vaultEntryId: 'e1',
            ),
            DeploySecretBinding(
              projectId: 'p',
              environment: VaultEnv.prod,
              envVar: 'B_KEY',
              vaultEntryId: 'e2',
            ),
            DeploySecretBinding(
              projectId: 'q',
              environment: VaultEnv.staging,
              envVar: 'B_KEY',
              vaultEntryId: 'e3',
            ),
          ],
      vaultUnlocked: unlocked,
    );

    test('keeps only the environment\'s bindings and lists the missing ones', () {
      final p = plan();
      expect(p.bindings, {'A_KEY': 'e1'});
      expect(p.missingBindings, ['B_KEY']);
      expect(p.blocker, contains('B_KEY'));
      expect(p.canStart, isFalse);
    });

    test('a locked vault blocks only a recipe that needs secrets', () {
      final bound = [
        for (final n in ['A_KEY', 'B_KEY'])
          DeploySecretBinding(projectId: 'p', environment: VaultEnv.staging, envVar: n, vaultEntryId: n),
      ];
      expect(plan(b: bound).canStart, isTrue);
      expect(plan(b: bound, unlocked: false).blocker, 'Unlock the vault to deploy from this machine');
    });

    test('refuses an environment the recipe does not list', () {
      expect(() => plan(env: VaultEnv.prod), throwsFormatException);
    });
  });
}
