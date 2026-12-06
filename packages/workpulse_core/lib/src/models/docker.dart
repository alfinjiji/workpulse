import 'package:meta/meta.dart';

import '../failures.dart';
import 'project.dart';

/// Whether WorkPulse can talk to the Docker daemon.
enum DockerAccess { ok, notRunning, noPermission }

enum ContainerState { running, restarting, paused, created, exited, dead }

enum ContainerHealth { none, starting, healthy, unhealthy }

@immutable
class ContainerInfo {
  const ContainerInfo({
    required this.id,
    required this.name,
    required this.service,
    required this.image,
    required this.project,
    required this.state,
    this.health = ContainerHealth.none,
    this.cpuPercent = 0,
    this.memoryBytes = 0,
    this.ports = const [],
    this.startedAt,
  });
  final String id;
  final String name;
  final String service;
  final String image;

  /// The `com.docker.compose.project` label.
  final String project;
  final ContainerState state;
  final ContainerHealth health;
  final double cpuPercent;
  final int memoryBytes;

  /// e.g. `8080→80`
  final List<String> ports;
  final DateTime? startedAt;

  bool get isRunning => state == ContainerState.running;

  /// Not running and not about to: `docker rm` can remove it as it is.
  bool get isStopped =>
      state == ContainerState.exited || state == ContainerState.dead || state == ContainerState.created;

  ContainerInfo copyWith({ContainerState? state, ContainerHealth? health, DateTime? startedAt}) =>
      ContainerInfo(
        id: id,
        name: name,
        service: service,
        image: image,
        project: project,
        state: state ?? this.state,
        health: health ?? this.health,
        cpuPercent: cpuPercent,
        memoryBytes: memoryBytes,
        ports: ports,
        startedAt: startedAt ?? this.startedAt,
      );
}

enum DockerEventKind {
  start,
  stop,

  /// A signal was sent (`docker stop` sends SIGTERM first, `docker kill` SIGKILL).
  kill,
  die,
  oom,
  restart,
  healthUnhealthy,
}

@immutable
class DockerEvent {
  const DockerEvent({
    required this.kind,
    required this.containerId,
    required this.containerName,
    required this.project,
    required this.at,
    this.exitCode,
    this.signal,
  });
  final DockerEventKind kind;
  final String containerId;
  final String containerName;
  final String project;
  final DateTime at;
  final int? exitCode;

  /// For [DockerEventKind.kill]: the signal number (15 = SIGTERM, 9 = SIGKILL).
  final int? signal;
}

/// `GET /system/df`, in bytes.
@immutable
class DiskUsage {
  const DiskUsage({
    required this.images,
    required this.imagesReclaimable,
    required this.containers,
    required this.containersReclaimable,
    required this.volumes,
    required this.volumesReclaimable,
    required this.buildCache,
    required this.buildCacheReclaimable,
    this.unusedImages = 0,
    this.orphanedVolumes = 0,
    this.stoppedContainers = 0,
    this.byProject = const {},
    this.volumeList = const [],
  });
  final int images;
  final int imagesReclaimable;
  final int containers;
  final int containersReclaimable;
  final int volumes;
  final int volumesReclaimable;
  final int buildCache;
  final int buildCacheReclaimable;
  final int unusedImages;
  final int orphanedVolumes;
  final int stoppedContainers;

  /// Images and volumes per compose project (from labels). The key `''`
  /// holds what no project claims.
  final Map<String, ProjectDiskUsage> byProject;

  /// Every volume, for reviewing them one by one.
  final List<VolumeUsage> volumeList;

  int get total => images + containers + volumes + buildCache;

  /// What "Clean up safe items" can free. Volumes are never included.
  int get safeReclaimable => imagesReclaimable + containersReclaimable + buildCacheReclaimable;
}

/// One Docker volume from `/system/df`.
@immutable
class VolumeUsage {
  const VolumeUsage({required this.name, required this.size, required this.refCount, this.project});
  final String name;
  final int size;

  /// Containers (running or stopped) that mount it. 0 = orphaned.
  final int refCount;

  /// The compose project that created it, from its label.
  final String? project;

  bool get orphaned => refCount == 0;
}

@immutable
class ProjectDiskUsage {
  const ProjectDiskUsage({required this.images, required this.volumes});
  final int images;
  final int volumes;
  int get total => images + volumes;
}

/// What a single cleanup action removes. Volumes are never pruned in bulk.
enum PruneTarget { unusedImages, buildCache, stoppedContainers }

/// The state of the one-active-project switcher. A combined project's repos
/// count as one project: their stacks run together ([SwitchActive.also]).
sealed class SwitchState {
  const SwitchState();

  /// Every repo whose stack is (or is being brought) up: the one started
  /// plus the other repos of its combined project.
  List<Project> get stack => switch (this) {
    SwitchActive(:final project, :final also) ||
    SwitchStarting(:final project, :final also) ||
    SwitchFailed(:final project, :final also) => [project, ...also],
    SwitchStopping(:final from) => [from],
    SwitchIdle() => const [],
  };

  /// Whether [p]'s stack belongs to this state's project.
  bool covers(Project p) => stack.any((s) => s.id == p.id);
}

final class SwitchIdle extends SwitchState {
  const SwitchIdle();
}

/// [from] is going down: to start [to], or on its own (Down) when [to] is null.
final class SwitchStopping extends SwitchState {
  const SwitchStopping({required this.from, this.to, this.done = 0, this.total = 0});
  final Project from;
  final Project? to;

  /// Containers of [from] no longer running, out of [total] (0 = not known yet).
  final int done;
  final int total;
}

final class SwitchStarting extends SwitchState {
  const SwitchStarting({
    required this.project,
    required this.running,
    required this.total,
    this.also = const [],
  });
  final Project project;

  /// The other repos of [project]'s combined project, started with it.
  final List<Project> also;

  /// Containers running / total, across every repo.
  final int running;
  final int total;
}

final class SwitchActive extends SwitchState {
  const SwitchActive({required this.project, required this.since, this.also = const []});
  final Project project;

  /// The other repos of [project]'s combined project, running with it.
  final List<Project> also;
  final DateTime since;
}

final class SwitchFailed extends SwitchState {
  const SwitchFailed({required this.project, required this.failure, this.also = const []});
  final Project project;
  final List<Project> also;
  final AppFailure failure;
}
