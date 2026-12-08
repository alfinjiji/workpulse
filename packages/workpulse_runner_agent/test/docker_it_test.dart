// Integration test against the real Docker daemon. Skipped unless WORKPULSE_DOCKER_IT=1:
//   WORKPULSE_DOCKER_IT=1 dart test test/docker_it_test.dart

import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

final _enabled = Platform.environment['WORKPULSE_DOCKER_IT'] == '1';

void main() {
  final skip = _enabled ? null : 'set WORKPULSE_DOCKER_IT=1 to run against the local Docker daemon';

  test('ProcHostProbe matches nproc and /proc/meminfo', () async {
    final nproc = int.parse((await Process.run('nproc', ['--all'])).stdout.toString().trim());
    final cap = ProcHostProbe().capability();
    expect(cap.cpus, nproc);
    expect(cap.memoryMb, greaterThan(0));
    expect(cap.arch, anyOf('x64', 'arm64'));
  }, skip: skip);

  test('DockerDiskProbe measures the data root without host mounts', () async {
    final d = (await DockerDiskProbe().measure())!;
    expect(d.rootDir, isNotEmpty);
    expect(d.totalBytes, greaterThan(d.freeBytes));
    // When the data root is visible here (agent run on the host), df agrees within 1 GiB.
    final local = await Process.run('df', ['-Pk', d.rootDir!]);
    if (local.exitCode == 0) {
      final cols = local.stdout.toString().trim().split('\n').last.split(RegExp(r'\s+'));
      final freeBytes = int.parse(cols[3]) * 1024;
      expect((freeBytes - d.freeBytes).abs(), lessThan(1024 * 1024 * 1024));
    }
    final left = await Process.run('docker', ['ps', '-aq', '--filter', 'label=workpulse.role=probe']);
    expect(left.stdout.toString().trim(), isEmpty, reason: 'the probe container is removed');
  }, skip: skip);

  test(
    'runner and dind containers carry the per-job --cpus / --memory',
    () async {
      final docker = CliDocker();
      final spec = SlotSpec(repo: 'local/limits-it', cls: 'wp-it', n: 1, namePrefix: 'wp-it');
      final vols = SlotVolumes(spec.slotId);
      final labels = {agentLabel: '1', slotLabel: spec.slotId};
      const limits = JobLimits(cpus: 1.5, memoryMb: 1536);
      final hasRunnerImage =
          (await Process.run('docker', ['image', 'inspect', 'workpulse-runner:22.04'])).exitCode == 0;
      try {
        await docker.createNetwork(spec.network, labels);
        for (final v in [...vols.recycled, vols.toolCache]) {
          await docker.createVolume(v, labels);
        }
        await docker.run(Supervisor.dindSpec(spec, limits: limits));
        final names = [spec.dindContainer];
        if (hasRunnerImage) {
          final base = Supervisor.runnerSpec(spec, 'workpulse-runner:22.04', 'unused', limits: limits);
          await docker.run(
            ContainerSpec(
              name: base.name,
              image: base.image,
              labels: base.labels,
              network: base.network,
              env: {...base.env, 'WP_SMOKE_TEST': '1'},
              mounts: base.mounts,
              limits: base.limits,
            ),
          );
          names.add(spec.runnerContainer);
        }
        for (final n in names) {
          expect(await docker.inspectLimits(n), (1500000000, 1536 * 1024 * 1024), reason: n);
        }
      } finally {
        await docker.removeContainers([spec.runnerContainer, spec.dindContainer]);
        await docker.removeVolumes([...vols.recycled, vols.toolCache]);
        await docker.removeNetworks([spec.network]);
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
