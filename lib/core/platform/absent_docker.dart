import 'package:workpulse_core/workpulse_core.dart';

/// The Docker engine of a platform without Docker: nothing runs, and nothing
/// opens a socket. Screens that could still ask see an empty machine.
class AbsentDockerEngine implements DockerEngine {
  const AbsentDockerEngine();

  static const _failure = DockerFailure('Docker is not available on this device');

  @override
  Stream<List<ContainerInfo>> watchProject(String composeProject) => Stream.value(const []);

  @override
  Stream<Set<String>> watchRunningProjects() => Stream.value(const {});

  @override
  Stream<List<ContainerInfo>> watchStopped() => Stream.value(const []);

  @override
  Stream<DockerEvent> events() => const Stream.empty();

  @override
  Stream<String> logs(String containerId, {int tail = 200}) => const Stream.empty();

  @override
  Future<DiskUsage> systemDf() async => throw _failure;

  @override
  Future<AppResult<void>> restart(String containerId) async => const Err(_failure);

  @override
  Future<AppResult<void>> stop(String containerId) async => const Err(_failure);

  @override
  Future<AppResult<void>> remove(String containerId) async => const Err(_failure);

  @override
  Future<AppResult<int>> prune(PruneTarget target) async => const Err(_failure);

  @override
  Future<AppResult<int>> pruneSafe() async => const Err(_failure);

  @override
  Future<AppResult<void>> removeVolume(String name) async => const Err(_failure);
}

/// No project folders on this device.
class NoWorkspaceSource implements WorkspaceSource {
  const NoWorkspaceSource();

  @override
  Future<List<LocalFolder>> scan(List<String> roots) async => const [];

  @override
  Future<LocalFolder?> inspect(String path) async => null;

  @override
  Future<ComposeEvidence?> composeEvidence() async => null;
}
