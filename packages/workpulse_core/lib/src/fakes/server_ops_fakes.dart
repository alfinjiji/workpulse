import '../failures.dart';
import '../models/servers.dart';
import '../ports/ports.dart';
import '../result.dart';
import '../servers/server_ops.dart';

/// [ServerOps] answering from memory: a busy-ish server per profile unless
/// [stats] says otherwise; ids in [unreachable] fail like a dead host.
class FakeServerOps implements ServerOps {
  FakeServerOps({
    Map<String, ServerStats>? stats,
    Set<String>? unreachable,
    this.onRun,
    DateTime Function()? clock,
  }) : stats = stats ?? {},
       unreachable = unreachable ?? {},
       _clock = clock ?? DateTime.now;

  final Map<String, ServerStats> stats;
  final Set<String> unreachable;
  final DateTime Function() _clock;

  /// Answers [run]; null: every action succeeds.
  MaintenanceResult Function(ServerProfile server, MaintenanceAction action)? onRun;

  /// (server id, action) for every [run], oldest first.
  final ran = <(String, MaintenanceAction)>[];

  /// How many times [sample] was called.
  int samples = 0;

  @override
  Future<AppResult<ServerStats>> sample(ServerProfile server) async {
    samples++;
    if (unreachable.contains(server.id)) {
      return Err(SshFailure("Couldn't connect to ${server.host}:${server.port}"));
    }
    return Ok(stats[server.id] ?? sampleStats(at: _clock(), seed: samples));
  }

  @override
  Future<AppResult<MaintenanceResult>> run(ServerProfile server, MaintenanceAction action) async {
    if (unreachable.contains(server.id)) {
      return Err(SshFailure("Couldn't connect to ${server.host}:${server.port}"));
    }
    // The real command must build (validates the container name).
    maintenanceCommand(action);
    ran.add((server.id, action));
    return Ok(
      onRun?.call(server, action) ??
          MaintenanceResult.of(
            exitCode: 0,
            output: switch (action.kind) {
              MaintenanceKind.dockerCleanup => 'Total reclaimed space: 1.2GB',
              MaintenanceKind.dropCaches => 'MemAvailable: 1048576 kB\nMemAvailable: 1572864 kB',
              _ => 'done',
            },
          ),
    );
  }
}

const _gb = 1024 * 1024 * 1024;

/// A plausible server: 4 cores, 8 GB RAM (about 70% used), 80 GB disk, Docker.
ServerStats sampleStats({required DateTime at, int seed = 0}) => ServerStats(
  at: at,
  cpuTimes: ServerCpuTicks(idle: 1000 + seed * 70, total: 1000 + seed * 100),
  cpuPercent: 20 + (seed * 7 % 30).toDouble(),
  cpus: 4,
  memTotal: 8 * _gb,
  memAvailable: (2.4 * _gb).round(),
  swapTotal: 2 * _gb,
  swapFree: (1.8 * _gb).round(),
  load1: 0.8,
  load5: 0.7,
  load15: 0.6,
  uptime: const Duration(days: 23, hours: 4),
  diskTotal: 80 * _gb,
  diskAvailable: 30 * _gb,
  os: 'Ubuntu 24.04.1 LTS',
  kernel: '6.8.0-49-generic',
  sudo: SudoAccess.passwordless,
  journalBytes: 640 * 1024 * 1024,
  hasDocker: true,
  containers: const [
    ContainerUsage(id: 'a1b2c3', name: 'api', cpuPercent: 12.5, memBytes: 1610612736, memPercent: 18.8),
    ContainerUsage(id: 'd4e5f6', name: 'postgres', cpuPercent: 3.1, memBytes: 943718400, memPercent: 11),
    ContainerUsage(id: 'a7b8c9', name: 'redis', cpuPercent: 0.4, memBytes: 52428800, memPercent: 0.6),
  ],
  stoppedContainers: 3,
  docker: const [
    DockerUsage(type: 'Images', sizeBytes: 6 * _gb, reclaimableBytes: 2 * _gb),
    DockerUsage(type: 'Containers', sizeBytes: 300 * 1024 * 1024, reclaimableBytes: 120 * 1024 * 1024),
    DockerUsage(type: 'Local Volumes', sizeBytes: 4 * _gb, reclaimableBytes: _gb),
    DockerUsage(type: 'Build Cache', sizeBytes: _gb, reclaimableBytes: _gb),
  ],
);
