import 'dart:convert';
import 'dart:io';

/// Every container, volume and network the agent creates carries this label, and the agent only
/// ever lists or removes resources that carry it.
const agentLabel = 'workpulse.agent';
const slotLabel = 'workpulse.slot';

/// `cache` on volumes that survive slot recycling and `make down` (tool cache); removed by `make clean`.
const kindLabel = 'workpulse.kind';
const kindCache = 'cache';

class DockerException implements Exception {
  DockerException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A named-volume mount. Bind mounts are deliberately not representable: runner and dind
/// containers must never see the host filesystem.
class VolumeMount {
  const VolumeMount(this.volume, this.target, {this.readOnly = false});
  final String volume;
  final String target;
  final bool readOnly;
}

/// CPU and memory limits of a job's containers (`docker run --cpus --memory`).
class JobLimits {
  const JobLimits({required this.cpus, required this.memoryMb});
  final double cpus;
  final int memoryMb;
}

class ContainerSpec {
  ContainerSpec({
    required this.name,
    required this.image,
    required this.labels,
    this.hostname,
    this.network,
    this.networkAliases = const [],
    this.env = const {},
    this.secretEnv = const {},
    this.mounts = const [],
    this.privileged = false,
    this.limits,
    this.command = const [],
  });

  final String name;
  final String image;
  final Map<String, String> labels;
  final String? hostname;
  final String? network;
  final List<String> networkAliases;

  /// Plain environment, passed as `--env K=V`.
  final Map<String, String> env;

  /// Secrets, passed as `--env K` with the value only in the docker CLI's own environment, so
  /// they never appear on a command line.
  final Map<String, String> secretEnv;
  final List<VolumeMount> mounts;
  final bool privileged;

  /// Null = unlimited.
  final JobLimits? limits;
  final List<String> command;
}

class ContainerStatus {
  ContainerStatus({required this.name, required this.running, required this.labels, this.exitCode});
  final String name;
  final bool running;
  final int? exitCode;
  final Map<String, String> labels;
}

class DockerResource {
  DockerResource(this.name, this.labels);
  final String name;
  final Map<String, String> labels;
}

/// What the supervisor needs from Docker. All list/remove calls are scoped to [agentLabel].
abstract interface class Docker {
  Future<void> createNetwork(String name, Map<String, String> labels);

  /// Creates [name] unless it already exists.
  Future<void> createVolume(String name, Map<String, String> labels);
  Future<void> run(ContainerSpec spec);

  /// All containers labelled [agentLabel]=1, running or not.
  Future<List<ContainerStatus>> listContainers();
  Future<List<DockerResource>> listVolumes();
  Future<List<DockerResource>> listNetworks();

  /// Force-removes those of [names] that carry [agentLabel]=1 (others are ignored).
  Future<void> removeContainers(Iterable<String> names);
  Future<void> removeVolumes(Iterable<String> names);
  Future<void> removeNetworks(Iterable<String> names);

  /// Last [lines] lines of a container's output (stdout and stderr), for diagnosing failed runners.
  Future<String> logsTail(String name, int lines);
}

/// [Docker] over the `docker` CLI.
class CliDocker implements Docker {
  CliDocker({this.executable = 'docker'});
  final String executable;

  static const _filter = 'label=$agentLabel=1';

  Future<String> _docker(List<String> args, {Map<String, String>? environment}) async {
    final r = await Process.run(executable, args, environment: environment, stdoutEncoding: utf8);
    if (r.exitCode != 0) {
      final err = (r.stderr as String).trim();
      throw DockerException('docker ${args.first} ${args.length > 1 ? args[1] : ''}: $err'.trim());
    }
    return r.stdout as String;
  }

  @override
  Future<void> createNetwork(String name, Map<String, String> labels) async {
    await _docker([
      'network',
      'create',
      for (final e in labels.entries) ...['--label', '${e.key}=${e.value}'],
      name,
    ]);
  }

  @override
  Future<void> createVolume(String name, Map<String, String> labels) async {
    final existing = await listVolumes();
    if (existing.any((v) => v.name == name)) return;
    await _docker([
      'volume',
      'create',
      for (final e in labels.entries) ...['--label', '${e.key}=${e.value}'],
      name,
    ]);
  }

  @override
  Future<void> run(ContainerSpec spec) async {
    final args = <String>[
      'run',
      '--detach',
      '--name',
      spec.name,
      for (final e in spec.labels.entries) ...['--label', '${e.key}=${e.value}'],
      if (spec.hostname != null) ...['--hostname', spec.hostname!],
      if (spec.network != null) ...['--network', spec.network!],
      for (final a in spec.networkAliases) ...['--network-alias', a],
      if (spec.privileged) '--privileged',
      if (spec.limits case final l?) ...['--cpus', _cpus(l.cpus), '--memory', '${l.memoryMb}m'],
      for (final m in spec.mounts) ...[
        '--mount',
        'type=volume,src=${m.volume},dst=${m.target}${m.readOnly ? ',readonly' : ''}',
      ],
      for (final e in spec.env.entries) ...['--env', '${e.key}=${e.value}'],
      for (final k in spec.secretEnv.keys) ...['--env', k],
      spec.image,
      ...spec.command,
    ];
    await _docker(args, environment: spec.secretEnv.isEmpty ? null : spec.secretEnv);
  }

  @override
  Future<List<ContainerStatus>> listContainers() async {
    final out = await _docker(['ps', '--all', '--no-trunc', '--filter', _filter, '--format', '{{json .}}']);
    return [
      for (final m in _jsonLines(out))
        ContainerStatus(
          name: m['Names'] as String? ?? '',
          running: m['State'] == 'running' || m['State'] == 'restarting',
          exitCode: _exitCode(m['Status'] as String? ?? ''),
          labels: parseLabels(m['Labels'] as String? ?? ''),
        ),
    ];
  }

  @override
  Future<List<DockerResource>> listVolumes() async {
    final out = await _docker(['volume', 'ls', '--filter', _filter, '--format', '{{json .}}']);
    return [
      for (final m in _jsonLines(out))
        DockerResource(m['Name'] as String? ?? '', parseLabels(m['Labels'] as String? ?? '')),
    ];
  }

  @override
  Future<List<DockerResource>> listNetworks() async {
    final out = await _docker(['network', 'ls', '--filter', _filter, '--format', '{{json .}}']);
    return [
      for (final m in _jsonLines(out))
        DockerResource(m['Name'] as String? ?? '', parseLabels(m['Labels'] as String? ?? '')),
    ];
  }

  @override
  Future<void> removeContainers(Iterable<String> names) async {
    final mine = {for (final c in await listContainers()) c.name};
    final targets = names.where(mine.contains).toList();
    if (targets.isEmpty) return;
    await _docker(['rm', '--force', '--volumes', ...targets]);
  }

  @override
  Future<void> removeVolumes(Iterable<String> names) async {
    final mine = {for (final v in await listVolumes()) v.name};
    final targets = names.where(mine.contains).toList();
    if (targets.isEmpty) return;
    await _docker(['volume', 'rm', '--force', ...targets]);
  }

  @override
  Future<void> removeNetworks(Iterable<String> names) async {
    final mine = {for (final n in await listNetworks()) n.name};
    final targets = names.where(mine.contains).toList();
    if (targets.isEmpty) return;
    await _docker(['network', 'rm', ...targets]);
  }

  @override
  Future<String> logsTail(String name, int lines) async {
    final r = await Process.run(executable, ['logs', '--tail', '$lines', name], stdoutEncoding: utf8);
    return '${r.stdout}${r.stderr}'.trim();
  }

  /// `docker inspect` `.Mounts` of a container.
  Future<List<Map<String, Object?>>> inspectMounts(String name) async {
    final out = await _docker(['inspect', '--format', '{{json .Mounts}}', name]);
    return (jsonDecode(out) as List<Object?>).cast<Map<String, Object?>>();
  }

  /// `docker inspect` CPU / memory limits of a container: (`NanoCpus`, `Memory` bytes); 0 = none.
  Future<(int, int)> inspectLimits(String name) async {
    final out = await _docker([
      'inspect',
      '--format',
      '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}',
      name,
    ]);
    final parts = out.trim().split(' ');
    return (int.parse(parts[0]), int.parse(parts[1]));
  }

  static String _cpus(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static Iterable<Map<String, Object?>> _jsonLines(String out) => const LineSplitter()
      .convert(out)
      .where((l) => l.trim().isNotEmpty)
      .map((l) => jsonDecode(l) as Map<String, Object?>);

  static int? _exitCode(String status) {
    final m = RegExp(r'^Exited \((-?\d+)\)').firstMatch(status);
    return m == null ? null : int.parse(m.group(1)!);
  }
}

/// Parses docker's `k=v,k2=v2` label column.
Map<String, String> parseLabels(String s) {
  final out = <String, String>{};
  for (final part in s.split(',')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    out[part.substring(0, i)] = part.substring(i + 1);
  }
  return out;
}
