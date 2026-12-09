import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

/// The Deployments screen's tabs.
enum DeploymentsTab {
  runs('Runs'),
  deployments('Deployments'),
  hosts('Hosts');

  const DeploymentsTab(this.label);
  final String label;
}

class DeploymentsTabController extends Notifier<DeploymentsTab> {
  @override
  DeploymentsTab build() => DeploymentsTab.runs;

  void select(DeploymentsTab tab) => state = tab;
}

final deploymentsTabProvider = NotifierProvider<DeploymentsTabController, DeploymentsTab>(
  DeploymentsTabController.new,
);

/// Projects with pipelines turned on (Settings → Pipelines), in the order
/// they were added.
final enabledPipelinesProvider = Provider<AsyncValue<List<PipelineProject>>>(
  (ref) => ref
      .watch(pipelineProjectsProvider)
      .whenData(
        (l) => [
          for (final p in l)
            if (p.enabled) p,
        ],
      ),
);

/// The project picked in the screen's project list (null: the first one).
class PickedPipeline extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String projectId) => state = projectId;
}

final pickedPipelineProvider = NotifierProvider<PickedPipeline, String?>(PickedPipeline.new);

/// The project whose Runs and Deployments are shown: the picked one while it
/// still has pipelines on, else the first.
final selectedPipelineProvider = Provider<PipelineProject?>((ref) {
  final list = ref.watch(enabledPipelinesProvider).value ?? const <PipelineProject>[];
  final picked = ref.watch(pickedPipelineProvider);
  return list.where((p) => p.projectId == picked).firstOrNull ?? list.firstOrNull;
});

// No automatic retry: errors show with a Retry button, and the adapters
// poll on their own. Data already shown stays while a refresh fails (the
// adapters emit their cache first), so an error then is only a banner.

/// A project's recent workflow runs, newest first.
final runsProvider = StreamProvider.family<List<WorkflowRun>, String>(
  (ref, projectId) => ref.watch(ciProviderProvider).watchRuns(projectId),
  retry: (_, _) => null,
);

/// A project's recent deployments, newest first.
final deploymentsProvider = StreamProvider.family<List<Deployment>, String>(
  (ref, projectId) => ref.watch(ciProviderProvider).watchDeployments(projectId),
  retry: (_, _) => null,
);

/// Every runner host with its last `status.json`.
final runnerHostsProvider = StreamProvider<List<RunnerHost>>(
  (ref) => ref.watch(runnerHostRepoProvider).watchHosts(),
  retry: (_, _) => null,
);

/// A job waiting for a slot, across hosts: the same job can sit in several
/// hosts' queues, so it is listed once with every host allowed to take it.
typedef WaitingJob = ({QueuedJob job, List<String> hosts});

/// The jobs waiting for a runner slot across every host, by class priority
/// (deploys first) then oldest first.
List<WaitingJob> waitingJobs(List<RunnerHost> hosts, {QueuePolicy policy = const QueuePolicy()}) {
  final byJob = <int, QueuedJob>{};
  for (final h in hosts) {
    for (final q in h.status?.queuedJobs ?? const <QueuedJob>[]) {
      byJob.putIfAbsent(q.jobId, () => q);
    }
  }
  final jobs = byJob.values.toList()..sort(policy.compare);
  return [for (final j in jobs) (job: j, hosts: allowedHosts(hosts, j))];
}

/// Names of the hosts that may take [job]: those with a slot of its class for
/// its repo, else (no such slot yet) those serving its class.
List<String> allowedHosts(List<RunnerHost> hosts, QueuedJob job) {
  bool hasSlot(RunnerHost h) =>
      h.status?.runners.any((r) => r.repo == job.repo && r.runnerClass == job.runnerClass) ?? false;
  bool servesClass(RunnerHost h) => h.status?.capability.classes.contains(job.runnerClass) ?? false;
  final withSlot = hosts.where(hasSlot);
  return [for (final h in withSlot.isEmpty ? hosts.where(servesClass) : withSlot) h.name];
}

/// The host whose queue holds a job of run [runId], if any.
RunnerHost? hostQueueing(List<RunnerHost> hosts, int runId) =>
    hosts.where((h) => h.status?.queuedJobs.any((q) => q.runId == runId) ?? false).firstOrNull;

/// The `.workpulse/deploy.yml` in a project's local clone: Ok(null) when
/// there is no clone or no recipe, an error naming the file when it doesn't
/// parse. Invalidate to read the file again.
final deployRecipeProvider = FutureProvider.family<AppResult<DeployRecipe?>, String>((ref, projectId) async {
  final projects = await ref.watch(projectsProvider.future);
  final project = projects.where((p) => p.id == projectId).firstOrNull;
  if (project == null) return const Ok(null);
  return ref.watch(deployRecipeSourceProvider).load(project);
});

/// Where Settings → Pipelines → deploy secrets should open (project and
/// environment), set by the Deploy dialog's "Bind vault entry"; the section
/// takes it once and clears it.
class DeploySecretsFocus extends Notifier<(String, VaultEnv)?> {
  @override
  (String, VaultEnv)? build() => null;

  void focus(String projectId, VaultEnv environment) => state = (projectId, environment);

  /// The pending focus, cleared.
  (String, VaultEnv)? take() {
    final f = state;
    state = null;
    return f;
  }
}

final deploySecretsFocusProvider = NotifierProvider<DeploySecretsFocus, (String, VaultEnv)?>(
  DeploySecretsFocus.new,
);
