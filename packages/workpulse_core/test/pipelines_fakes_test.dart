import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  group('Seed (pipelines)', () {
    test('three pipeline projects, one per seeded project', () {
      expect(Seed.pipelineProjects, hasLength(3));
      for (final p in Seed.pipelineProjects) {
        expect(Seed.projectById(p.projectId), isNotNull, reason: p.projectId);
      }
      expect(Seed.pipelineProjects.map((p) => p.hostMode).toSet(), HostMode.values.toSet());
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
      expect((await ci.dispatchDeploy('core-be', VaultEnv.prod, ref: 'main')).isOk, isTrue);
      final run = (await ci.watchRuns('core-be').first).first;
      expect((run.name, run.status, run.event), ('Deploy', RunStatus.queued, 'workflow_dispatch'));
      final d = (await ci.watchDeployments('core-be').first).first;
      expect((d.environment, d.state, d.vaultEnv), ('production', DeploymentState.queued, VaultEnv.prod));
      ci.failWrites = true;
      expect(
        (await ci.dispatchDeploy('core-be', VaultEnv.prod, ref: 'main')).errorOrNull,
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
      final queued = (await ci.watchRuns('nestofar').first).firstWhere((r) => r.status == RunStatus.queued);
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
    final recipe = DeployRecipe(
      command: './deploy.sh',
      environments: const [VaultEnv.staging],
      env: const ['API_KEY'],
    );

    test('runs the recipe and never prints secret values', () async {
      final deployer = FakeLocalDeployer();
      final run = (await deployer.deploy(
        'nestofar',
        recipe,
        environment: VaultEnv.staging,
        secrets: const {'API_KEY': 'sk_live_supersecret'},
      )).valueOrNull!;
      final lines = await run.output.toList();
      expect(await run.exitCode, 0);
      expect(lines.first, r'$ ./deploy.sh');
      expect(lines.last, 'Done.');
      expect(lines.join('\n'), isNot(contains('sk_live_supersecret')));
    });

    test('refuses other environments, missing secrets and a second deploy', () async {
      final deployer = FakeLocalDeployer(latency: const Duration(milliseconds: 50));
      expect(
        (await deployer.deploy(
          'nestofar',
          recipe,
          environment: VaultEnv.prod,
          secrets: const {'API_KEY': 'x'},
        )).errorOrNull,
        isA<UnknownFailure>(),
      );
      expect(
        (await deployer.deploy(
          'nestofar',
          recipe,
          environment: VaultEnv.staging,
          secrets: const {},
        )).errorOrNull,
        isA<VaultFailure>(),
      );
      final first = (await deployer.deploy(
        'nestofar',
        recipe,
        environment: VaultEnv.staging,
        secrets: const {'API_KEY': 'x'},
      )).valueOrNull!;
      expect(
        (await deployer.deploy(
          'nestofar',
          recipe,
          environment: VaultEnv.staging,
          secrets: const {'API_KEY': 'x'},
        )).errorOrNull,
        isA<ConflictFailure>(),
      );
      await first.cancel();
      expect(await first.exitCode, 130);
      expect((await first.output.toList()).last, 'Cancelled.');
      // Finished, so the project can deploy again.
      await Future<void>.delayed(Duration.zero);
      expect(
        (await deployer.deploy(
          'nestofar',
          recipe,
          environment: VaultEnv.staging,
          secrets: const {'API_KEY': 'x'},
        )).isOk,
        isTrue,
      );
    });

    test('a failing command exits non-zero', () async {
      final deployer = FakeLocalDeployer()..exitCode = 1;
      final run = (await deployer.deploy(
        'nestofar',
        recipe,
        environment: VaultEnv.staging,
        secrets: const {'API_KEY': 'x'},
      )).valueOrNull!;
      expect(await run.exitCode, 1);
      expect((await run.output.toList()).last, 'Failed.');
    });
  });
}
