import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'app_settings.dart';
import 'platform/capabilities.dart';

/// Wiring for every port. Until each real adapter lands (tasks 07–16) the
/// ports are backed by the in-memory fakes from `workpulse_core`.
///
/// Tests override [demoLatencyProvider] and [resourceIntervalProvider] with
/// [Duration.zero] so no timers are left pending.

/// Simulated network/process time for the fakes, so busy states are visible.
final demoLatencyProvider = Provider<Duration>((_) => const Duration(milliseconds: 350));

/// How often the sidebar meter refreshes.
final resourceIntervalProvider = Provider<Duration>((_) => const Duration(seconds: 5));

/// True while the ports are backed by the in-memory fakes. Screens use it to
/// show demo hints (e.g. the sample vault passphrase).
final demoModeProvider = Provider<bool>((_) => true);

/// The vault locks itself after this much idle time; null turns it off.
final vaultAutoLockProvider = Provider<Duration?>(
  (ref) => Duration(minutes: ref.watch(appSettingsProvider).autoLockMinutes),
);

/// Ask before opening a production shell (Settings → Servers can turn it off).
final confirmProdProvider = Provider<bool>((ref) => ref.watch(appSettingsProvider).confirmProd);

/// Copied secrets are cleared from the clipboard after this delay.
final clipboardClearDelayProvider = Provider<Duration>((_) => const Duration(seconds: 30));

final capabilitiesProvider = Provider<Capabilities>((_) => Capabilities.current());

/// Starts signed out, as a first launch does. The fake approves the device
/// code by itself after a few seconds.
final githubAuthProvider = Provider<GitHubAuth>(
  (ref) => FakeGitHubAuth(latency: ref.watch(demoLatencyProvider)),
);

final projectRegistryProvider = Provider<ProjectRegistry>((_) => FakeProjectRegistry());

final boardRepoProvider = Provider<GitHubBoardRepo>(
  (ref) => FakeGitHubBoardRepo(latency: ref.watch(demoLatencyProvider)),
);

final pullRepoProvider = Provider<PullRepo>((_) => FakePullRepo());

final _fakeDockerProvider = Provider<FakeDockerEngine>(
  (ref) => FakeDockerEngine(latency: ref.watch(demoLatencyProvider)),
);

final dockerEngineProvider = Provider<DockerEngine>((ref) => ref.watch(_fakeDockerProvider));

final _fakeComposeProvider = Provider<FakeComposeRunner>(
  (ref) => FakeComposeRunner(ref.watch(_fakeDockerProvider), latency: ref.watch(demoLatencyProvider)),
);

final composeRunnerProvider = Provider<ComposeRunner>((ref) => ref.watch(_fakeComposeProvider));

final projectSwitcherProvider = Provider<ProjectSwitcher>(
  (ref) => FakeProjectSwitcher(
    ref.watch(_fakeComposeProvider),
    latency: ref.watch(demoLatencyProvider),
    active: Seed.nestofar,
  ),
);

final terminalLauncherProvider = Provider<TerminalLauncher>((_) => FakeTerminalLauncher());

final vaultRepoProvider = Provider<VaultRepo>(
  (ref) => FakeVaultRepo(latency: ref.watch(demoLatencyProvider)),
);

final serverRepoProvider = Provider<ServerRepo>((_) => FakeServerRepo());

final sshConnectorProvider = Provider<SshConnector>(
  (ref) => FakeSshConnector(latency: ref.watch(demoLatencyProvider)),
);

final systemMonitorProvider = Provider<SystemMonitor>((_) => FakeSystemMonitor());

final notificationCenterProvider = Provider<NotificationCenter>((_) => FakeNotificationCenter());

final updaterProvider = Provider<Updater>((ref) => FakeUpdater(step: ref.watch(demoLatencyProvider) ~/ 3));

final notesRepoProvider = Provider<NotesRepo>((_) => FakeNotesRepo());

// ---------------------------------------------------------------------------
// Shared state read by the shell (title bar + sidebar) and several screens.

final accountProvider = StreamProvider<GitHubAccount?>((ref) => ref.watch(githubAuthProvider).watchAccount());

final projectsProvider = StreamProvider<List<Project>>(
  (ref) => ref.watch(projectRegistryProvider).watchProjects(),
);

final switchStateProvider = StreamProvider<SwitchState>((ref) => ref.watch(projectSwitcherProvider).state);

/// Containers of a compose project, live.
final containersProvider = StreamProvider.family<List<ContainerInfo>, String>(
  (ref, project) => ref.watch(dockerEngineProvider).watchProject(project),
);

final serversProvider = StreamProvider<List<ServerProfile>>(
  (ref) => ref.watch(serverRepoProvider).watchServers(),
);

final pullsProvider = StreamProvider<List<PullRequest>>((ref) => ref.watch(pullRepoProvider).watch());

final notificationsProvider = StreamProvider<List<AppNotification>>(
  (ref) => ref.watch(notificationCenterProvider).watch(),
);

final unreadCountProvider = Provider<int>(
  (ref) => ref.watch(notificationsProvider).value?.where((n) => !n.read).length ?? 0,
);

final resourcesProvider = StreamProvider<ResourceSnapshot>(
  (ref) => ref.watch(systemMonitorProvider).watch(ref.watch(resourceIntervalProvider)),
);

final latestReleaseProvider = FutureProvider<Release?>(
  (ref) => ref.watch(updaterProvider).latest(prerelease: ref.watch(appSettingsProvider).includePrereleases),
);

/// The project whose board (and vault tab, terminal, …) is in focus.
class SelectedProject extends Notifier<String> {
  @override
  String build() => Seed.nestofar.id;

  void select(String projectId) => state = projectId;
}

final selectedProjectProvider = NotifierProvider<SelectedProject, String>(SelectedProject.new);

/// The update version the user dismissed from the sidebar card.
/// Persisted to settings in task 15 (#15).
class DismissedUpdate extends Notifier<String?> {
  @override
  String? build() => null;

  void dismiss(String version) => state = version;
}

final dismissedUpdateProvider = NotifierProvider<DismissedUpdate, String?>(DismissedUpdate.new);
