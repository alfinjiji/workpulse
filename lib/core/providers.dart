import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'package:http/http.dart' as http;

import '../features/auth/data/github_auth.dart';
import '../features/board/data/github_board_repo.dart';
import '../features/projects/data/github_project_registry.dart';
import '../features/pulls/data/github_pull_repo.dart';
import 'app_settings.dart';
import 'github/api_cache.dart';
import 'github/github_client.dart';
import 'sync/db_outbox_store.dart';
import 'secure_storage.dart';
import 'settings_store.dart';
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

/// `--dart-define=WORKPULSE_DEMO=true` runs every port on fakes (sample data).
const kDemoBuild = bool.fromEnvironment('WORKPULSE_DEMO');

/// OAuth App client id with Device Flow enabled (`--dart-define=GITHUB_CLIENT_ID=…`).
const kGitHubClientId = String.fromEnvironment('GITHUB_CLIENT_ID');

/// True when GitHub (auth, boards, PRs) runs on fakes.
final githubDemoProvider = Provider<bool>((_) => kDemoBuild);

final httpClientProvider = Provider<http.Client>((ref) {
  final c = http.Client();
  ref.onDispose(c.close);
  return c;
});

final secureStoreProvider = Provider<SecureStore>((_) => defaultSecureStore());

final Provider<GitHubClient> githubClientProvider = Provider<GitHubClient>(
  (ref) => GitHubClient(
    http: ref.watch(httpClientProvider),
    token: () => ref.read(secureStoreProvider).read(SecureKeys.githubToken),
    // A revoked token sends the user back to Sign in; queued work stays.
    onUnauthorized: () => ref.read(githubAuthProvider).signOut(),
  ),
);

final Provider<GitHubAuth> githubAuthProvider = Provider<GitHubAuth>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeGitHubAuth(latency: ref.watch(demoLatencyProvider))
      : GitHubDeviceFlowAuth(
          clientId: kGitHubClientId,
          http: ref.watch(httpClientProvider),
          store: ref.watch(secureStoreProvider),
          api: ref.watch(githubClientProvider),
        ),
);

/// The real registry when GitHub is live (link / unlink repos), else null.
final githubRegistryProvider = Provider<GitHubProjectRegistry?>(
  (ref) => ref.watch(githubDemoProvider)
      ? null
      : GitHubProjectRegistry(ref.watch(settingsStoreProvider), ref.watch(githubClientProvider)),
);

final projectRegistryProvider = Provider<ProjectRegistry>(
  (ref) => ref.watch(githubRegistryProvider) ?? FakeProjectRegistry(),
);

Future<Project?> _projectById(Ref ref, String id) async {
  final list = await ref.read(projectRegistryProvider).watchProjects().first;
  return list.where((p) => p.id == id).firstOrNull;
}

/// Queued board writes, kept across restarts.
final outboxStoreProvider = Provider<OutboxStore>((ref) => DbOutboxStore(ref.watch(databaseProvider)));

final boardRepoProvider = Provider<GitHubBoardRepo>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeGitHubBoardRepo(latency: ref.watch(demoLatencyProvider));
  final repo = GitHubBoardRepoImpl(
    client: ref.watch(githubClientProvider),
    cache: ref.watch(apiCacheProvider),
    projects: (id) => _projectById(ref, id),
    outbox: ref.watch(outboxStoreProvider),
  );
  ref.onDispose(repo.dispose);
  return repo;
});

/// Changes other people made on boards, from poll diffs (task 14 notifies).
final boardChangesProvider = StreamProvider<BoardChange>((ref) => ref.watch(boardRepoProvider).changes());

/// A queued change lost to a newer GitHub copy (shown as a toast).
final syncConflictsProvider = StreamProvider<SyncConflict>((ref) => ref.watch(boardRepoProvider).conflicts());

final pullRepoProvider = Provider<PullRepo>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakePullRepo()
      : GitHubPullRepoImpl(
          client: ref.watch(githubClientProvider),
          cache: ref.watch(apiCacheProvider),
          projects: ref.watch(projectRegistryProvider),
        ),
);

final _fakeDockerProvider = Provider<FakeDockerEngine>(
  (ref) => FakeDockerEngine(
    latency: ref.watch(demoLatencyProvider),
    running: ref.watch(githubDemoProvider) ? const {'nestofar'} : const {},
  ),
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
    active: ref.watch(githubDemoProvider) ? Seed.nestofar : null,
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
  String build() {
    // Keep the selection valid as projects are linked or removed.
    ref.listen(projectsProvider, (_, next) {
      final ids = next.value?.map((p) => p.id).toList() ?? const <String>[];
      if (ids.isNotEmpty && !ids.contains(state)) state = ids.first;
    });
    return ref.read(projectsProvider).value?.firstOrNull?.id ??
        (ref.read(githubDemoProvider) ? Seed.nestofar.id : '');
  }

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
