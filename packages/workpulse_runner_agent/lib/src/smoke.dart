import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart' show CapacityConfig;

import 'capability.dart';
import 'config.dart';
import 'docker.dart';
import 'log.dart';
import 'supervisor.dart';

/// `wp_agent --smoke-test`: starts one dind + runner pair exactly like a real slot, but the runner
/// skips GitHub (WP_SMOKE_TEST=1) and runs `docker run hello-world` plus a `_ping` over
/// /var/run/docker.sock instead. Checks that neither container has a host mount, then removes
/// everything it created. Returns a process exit code.
Future<int> smokeTest({required CliDocker docker, required Log log, required String runnerImage}) async {
  final spec = SlotSpec(repo: 'local/smoke', cls: 'wp-smoke', n: 1, namePrefix: 'wp-smoke');
  final vols = SlotVolumes(spec.slotId);
  final labels = {agentLabel: '1', slotLabel: spec.slotId};
  // The default per-job budget, as a schema 2 host would apply it.
  final cores = ProcHostProbe().capability().cpus;
  const budget = CapacityConfig();
  final limits = JobLimits(cpus: budget.jobCpus(cores), memoryMb: budget.jobMemoryMb);
  final base = Supervisor.runnerSpec(spec, runnerImage, 'unused', limits: limits);
  final runner = ContainerSpec(
    name: base.name,
    image: base.image,
    labels: base.labels,
    hostname: base.hostname,
    network: base.network,
    env: {...base.env, 'WP_SMOKE_TEST': '1'},
    mounts: base.mounts,
    limits: base.limits,
  );
  var ok = false;
  try {
    await docker.createNetwork(spec.network, labels);
    for (final v in [...vols.recycled, vols.toolCache]) {
      await docker.createVolume(v, labels);
    }
    await docker.run(Supervisor.dindSpec(spec, limits: limits));
    await docker.run(runner);
    log.info('started ${spec.dindContainer} + ${spec.runnerContainer}; waiting for the runner to finish');

    ContainerStatus? done;
    for (var i = 0; i < 180 && done == null; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final c = (await docker.listContainers()).where((c) => c.name == spec.runnerContainer);
      if (c.isNotEmpty && !c.first.running) done = c.first;
    }
    stdout.writeln(await docker.logsTail(spec.runnerContainer, 60));
    if (done == null) {
      log.error('runner did not finish within 180s');
    } else if (done.exitCode != 0) {
      log.error('runner exited with code ${done.exitCode}');
    } else {
      ok = true;
    }

    for (final name in [spec.dindContainer, spec.runnerContainer]) {
      final mounts = await docker.inspectMounts(name);
      final types = {for (final m in mounts) m['Type']};
      log.info(
        '$name mounts: ${jsonEncode([for (final m in mounts) '${m['Type']}:${m['Name']}->${m['Destination']}'])}',
      );
      if (types.any((t) => t != 'volume')) {
        log.error('$name has a non-volume mount: $types');
        ok = false;
      }
      final (nanoCpus, memory) = await docker.inspectLimits(name);
      final wantCpus = (limits.cpus * 1e9).round(), wantMemory = limits.memoryMb * 1024 * 1024;
      log.info('$name limits: NanoCpus=$nanoCpus Memory=$memory');
      if (nanoCpus != wantCpus || memory != wantMemory) {
        log.error('$name limits are not the job budget (want NanoCpus=$wantCpus Memory=$wantMemory)');
        ok = false;
      }
    }
  } on DockerException catch (e) {
    log.error('docker: $e');
  } finally {
    await docker.removeContainers([spec.runnerContainer, spec.dindContainer]);
    await docker.removeVolumes([...vols.recycled, vols.toolCache]);
    await docker.removeNetworks([spec.network]);
  }
  log.info(ok ? 'SMOKE TEST PASSED' : 'SMOKE TEST FAILED');
  return ok ? 0 : 1;
}
