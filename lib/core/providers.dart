import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../features/agents/data/agent_recovery.dart';
import '../features/agents/data/agent_scheduler.dart';
import '../features/agents/data/agent_step_runner.dart';
import '../features/agents/data/checks_runner.dart';
import '../features/agents/data/claude_cli_runtime.dart';
import '../features/agents/data/db_agent_chat_repo.dart';
import '../features/agents/data/db_agent_run_repo.dart';
import '../features/agents/data/db_lesson_store.dart';
import '../features/agents/data/git_agent_publisher.dart';
import '../features/agents/data/git_workspace.dart';
import '../features/agents/data/lesson_capture.dart';
import '../features/agents/data/ollama_local_model.dart';
import '../features/agents/data/resource_governor.dart';
import '../features/auth/data/github_auth.dart';
import '../features/hosted/data/docker_hosted_app_repo.dart';
import '../features/hosted/data/systemd_keep_awake.dart';
import '../features/board/data/github_board_repo.dart';
import '../features/deployments/data/db_deploy_secret_binding_store.dart';
import '../features/deployments/data/db_pipeline_project_store.dart';
import '../features/deployments/data/db_pipeline_queue_store.dart';
import '../features/deployments/data/file_deploy_recipe_source.dart';
import '../features/deployments/data/github_deploy_recipe_source.dart';
import '../features/deployments/data/github_actions_provider.dart';
import '../features/deployments/data/github_release_board_source.dart';
import '../features/deployments/data/github_repo_preparer.dart';
import '../features/deployments/data/http_publish_status_source.dart';
import '../features/deployments/data/local_deployer.dart';
import '../features/deployments/data/ssh_runner_host_repo.dart';
import '../features/docker/data/autostart_file.dart';
import '../features/docker/data/compose_runner.dart';
import '../features/docker/data/engine_client.dart';
import '../features/notes/data/drift_notes_repo.dart';
import '../features/notes/data/drive_sync.dart';
import '../features/notifications/data/db_notification_center.dart';
import '../features/notifications/data/desktop_notifier.dart';
import '../features/notifications/data/notification_sources.dart';
import '../features/projects/data/github_project_registry.dart';
import '../features/projects/data/workspace_scanner.dart';
import '../features/pulls/data/github_pull_repo.dart';
import '../features/update/data/github_updater.dart';
import '../features/servers/data/dartssh2_connector.dart';
import '../features/servers/data/db_server_repo.dart';
import '../features/settings/data/config_sync_scheduler.dart';
import '../features/settings/data/drift_config_sync.dart';
import '../features/servers/data/ssh_key_scanner.dart';
import '../features/servers/data/ssh_server_ops.dart';
import '../features/terminal/data/pty_session.dart';
import '../features/usage/data/auto_clean_scheduler.dart';
import '../features/usage/data/disk_tools.dart';
import '../features/usage/data/system_details.dart';
import '../features/usage/data/system_monitor.dart';
import '../features/vault/data/android_google_auth.dart';
import '../features/vault/data/device_auth.dart';
import 'platform/android_window.dart';
import '../features/vault/data/google_auth.dart';
import '../features/vault/data/sheets_vault_repo.dart';
import 'app_settings.dart';
import 'link_opener.dart';
import 'logging/crash_reporting.dart';
import 'db/db_runtime_store.dart';
import 'github/api_cache.dart';
import 'github/github_client.dart';
import 'sync/db_outbox_store.dart';
import 'sync/github_sync.dart';
import 'sync/github_sync_repo.dart';
import 'sync/drift_config_state.dart';
import 'secure_storage.dart';
import 'settings_store.dart';
import 'platform/absent_docker.dart';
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
final demoModeProvider = Provider<bool>((ref) => ref.watch(githubDemoProvider));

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

/// Only for a GitHub App with expiring user tokens (to refresh them).
const kGitHubClientSecret = String.fromEnvironment('GITHUB_CLIENT_SECRET');

/// True when GitHub (auth, boards, PRs) runs on fakes.
final githubDemoProvider = Provider<bool>((_) => kDemoBuild);

final httpClientProvider = Provider<http.Client>((ref) {
  final c = http.Client();
  ref.onDispose(c.close);
  return c;
});

final secureStoreProvider = Provider<SecureStore>((_) => defaultSecureStore());

/// Where sign-ins are kept (keyring or the private file), for Settings.
final secretStoreStatusProvider = Provider<SecretStoreStatus?>((ref) {
  final store = ref.watch(secureStoreProvider);
  return store is ResilientSecureStore ? store.status : null;
});

final Provider<GitHubClient> githubClientProvider = Provider<GitHubClient>(
  (ref) => GitHubClient(
    http: ref.watch(httpClientProvider),
    token: () => ref.read(secureStoreProvider).read(SecureKeys.githubToken),
    // A revoked token sends the user back to Sign in (after a refresh
    // attempt); queued work stays. A 401 for an old token changes nothing.
    onUnauthorized: (used) {
      final auth = ref.read(githubAuthProvider);
      unawaited(auth is GitHubDeviceFlowAuth ? auth.handleUnauthorized(used) : auth.signOut());
    },
  ),
);

final Provider<GitHubAuth> githubAuthProvider = Provider<GitHubAuth>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeGitHubAuth(latency: ref.watch(demoLatencyProvider))
      : GitHubDeviceFlowAuth(
          clientId: kGitHubClientId,
          clientSecret: kGitHubClientSecret,
          http: ref.watch(httpClientProvider),
          store: ref.watch(secureStoreProvider),
          api: ref.watch(githubClientProvider),
        ),
);

/// The real registry when GitHub is live (link / unlink repos), else null.
final githubRegistryProvider = Provider<GitHubProjectRegistry?>(
  (ref) => ref.watch(githubDemoProvider)
      ? null
      : GitHubProjectRegistry(
          ref.watch(settingsStoreProvider),
          ref.watch(githubClientProvider),
          changes: ref.watch(configStateProvider),
        ),
);

/// Where local folders are found (a pretend machine in demo mode).
final workspaceSourceProvider = Provider<WorkspaceSource>((ref) {
  if (!ref.watch(capabilitiesProvider).hasPty) return const NoWorkspaceSource();
  return ref.watch(githubDemoProvider) ? FakeWorkspaceSource() : WorkspaceScanner();
});

/// Linked repos joined with their local folders, plus local-only projects.
final localProjectsServiceProvider = Provider<LocalProjectsService>((ref) {
  final service = LocalProjectsService(
    linked: ref.watch(githubRegistryProvider) ?? FakeProjectRegistry(),
    source: ref.watch(workspaceSourceProvider),
    store: ref.watch(githubDemoProvider) ? FakeRuntimeStore() : ref.watch(runtimeStoreProvider),
    roots: () => ref.read(appSettingsProvider).workspaceRoots,
  );
  ref.listen(appSettingsProvider.select((s) => s.workspaceRoots), (_, _) => service.rescan());
  ref.onDispose(service.dispose);
  return service;
});

final projectRegistryProvider = Provider<ProjectRegistry>((ref) => ref.watch(localProjectsServiceProvider));

/// Everything the Local page lists.
final localSnapshotProvider = StreamProvider<LocalSnapshot>(
  (ref) => ref.watch(localProjectsServiceProvider).watch(),
);

/// Linked and local-only projects: what can be started or opened in a
/// terminal. Board, PRs and the sidebar use [projectsProvider] (linked only).
final localProjectsProvider = Provider<List<Project>>(
  // Until the folders are scanned, the linked projects alone.
  (ref) => ref.watch(localSnapshotProvider).value?.all ?? ref.watch(projectsProvider).value ?? const [],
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
  (ref) => FakeDockerEngine(latency: ref.watch(demoLatencyProvider)),
);

final _fakeComposeProvider = Provider<FakeComposeRunner>(
  (ref) => FakeComposeRunner(ref.watch(_fakeDockerProvider), latency: ref.watch(demoLatencyProvider)),
);

final dockerEngineProvider = Provider<DockerEngine>((ref) {
  if (!ref.watch(capabilitiesProvider).hasDocker) return const AbsentDockerEngine();
  if (ref.watch(githubDemoProvider)) return ref.watch(_fakeDockerProvider);
  final engine = DockerEngineClient();
  ref.onDispose(engine.close);
  return engine;
});

/// Whether the Docker socket answers (and the user may use it).
final dockerAccessProvider = FutureProvider<DockerAccess>((ref) async {
  final engine = ref.watch(dockerEngineProvider);
  return engine is DockerEngineClient ? engine.access() : DockerAccess.ok;
});

final composeRunnerProvider = Provider<ComposeRunner>(
  (ref) => ref.watch(githubDemoProvider) ? ref.watch(_fakeComposeProvider) : DockerComposeRunner(),
);

/// Compose projects with running containers (ours and strays).
final runningStacksProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(dockerEngineProvider).watchRunningProjects(),
);

/// The last lines `docker compose` printed, for the log panel.
class ComposeLog extends Notifier<List<String>> {
  static const keep = 300;

  @override
  List<String> build() {
    final sub = ref.watch(composeRunnerProvider).output.listen((line) {
      final next = [...state, line];
      state = next.length > keep ? next.sublist(next.length - keep) : next;
    });
    ref.onDispose(sub.cancel);
    return const [];
  }

  void clear() => state = const [];
}

final composeLogProvider = NotifierProvider<ComposeLog, List<String>>(ComposeLog.new);

final runtimeStoreProvider = Provider<RuntimeStore>((ref) => DbRuntimeStore(ref.watch(databaseProvider)));

String get _home => Platform.environment['HOME'] ?? '';

final hostedAppRepoProvider = Provider<HostedAppRepo>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeHostedAppRepo()
      : DockerHostedAppRepo(backupRoot: p.join(_home, '.local', 'share', 'workpulse', 'backups')),
);

final keepAwakeProvider = Provider<KeepAwake>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeKeepAwake()
      : SystemdKeepAwake(unitDir: p.join(_home, '.config', 'systemd', 'user')),
);

/// Which apps are installed on this machine.
final hostedInstallsProvider = Provider<HostedInstalls>(
  (ref) =>
      HostedInstalls(ref.watch(githubDemoProvider) ? FakeRuntimeStore() : ref.watch(runtimeStoreProvider)),
);

/// The Hosted apps screen is a preview, off until turned on in Settings.
final hostedAppsEnabledProvider = Provider<bool>(
  (ref) =>
      ref.watch(capabilitiesProvider).hasDocker &&
      ref.watch(appSettingsProvider.select((s) => s.hostedAppsEnabled)),
);

final projectSwitcherProvider = Provider<ProjectSwitcher>((ref) {
  final local = ref.watch(localProjectsServiceProvider);
  if (ref.watch(githubDemoProvider)) {
    return FakeProjectSwitcher(
      ref.watch(_fakeComposeProvider),
      latency: ref.watch(demoLatencyProvider),
      active: Seed.nestofar,
      projects: () async => (await local.snapshot()).visible,
    );
  }
  final service = ProjectSwitchService(
    compose: ref.watch(composeRunnerProvider),
    engine: ref.watch(dockerEngineProvider),
    store: ref.watch(runtimeStoreProvider),
    projects: () async => (await local.snapshot()).visible,
    startTimeout: () => Duration(seconds: ref.read(appSettingsProvider).startTimeoutSeconds),
    hosted: () => HostedInstalls(ref.read(runtimeStoreProvider)).protectedProjects(),
  );
  // Finish or roll back a switch the last run did not complete.
  if (ref.watch(capabilitiesProvider).hasDocker) unawaited(service.recover());
  return service;
});

/// True when the session was started by the login autostart entry.
final launchedAtLoginProvider = Provider<bool>((_) => false);

/// Keeps the autostart entry in step with Settings → Start WorkPulse on login.
final autostartSyncProvider = Provider<void>((ref) {
  // The login autostart entry belongs to Docker & startup (desktop only).
  if (ref.watch(githubDemoProvider) || !ref.watch(capabilitiesProvider).hasDocker) return;
  final file = AutostartFile();
  unawaited(
    ref.read(appSettingsProvider.notifier).restored.then((_) {
      if (ref.mounted) unawaited(file.set(ref.read(appSettingsProvider).startOnLogin));
    }),
  );
  ref.listen(appSettingsProvider.select((s) => s.startOnLogin), (_, on) => file.set(on));
});

/// After a login autostart: the last project to bring back up, if nothing runs.
final autostartProjectProvider = FutureProvider<Project?>((ref) async {
  if (!ref.watch(launchedAtLoginProvider)) return null;
  await ref.read(appSettingsProvider.notifier).restored;
  if (!ref.read(appSettingsProvider).startOnLogin) return null;
  final switcher = ref.watch(projectSwitcherProvider);
  if (switcher is! ProjectSwitchService) return null;
  await switcher.ready;
  if (switcher.current is! SwitchIdle) return null;
  return switcher.lastProject();
});

final terminalLauncherProvider = Provider<TerminalLauncher>(
  (ref) => ref.watch(githubDemoProvider) ? FakeTerminalLauncher() : PtyTerminalLauncher(),
);

/// Desktop OAuth client for Google (`--dart-define=GOOGLE_CLIENT_ID=…`,
/// `GOOGLE_CLIENT_SECRET=…`; for installed apps the "secret" is not secret).
const kGoogleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
const kGoogleClientSecret = String.fromEnvironment('GOOGLE_CLIENT_SECRET');

/// Google sign-in for the vault; null in demo mode. Android uses the system
/// sheet (its OAuth client is matched by package and signing key).
final googleAuthProvider = Provider<GoogleAccount?>((ref) {
  if (ref.watch(githubDemoProvider)) return null;
  if (Platform.isAndroid) {
    return AndroidGoogleAuth(http: ref.watch(httpClientProvider), store: ref.watch(secureStoreProvider));
  }
  return GoogleAuth(
    clientId: kGoogleClientId,
    clientSecret: kGoogleClientSecret,
    http: ref.watch(httpClientProvider),
    store: ref.watch(secureStoreProvider),
    openBrowser: (url) => ref.read(linkOpenerProvider).open(url),
  );
});

final googleConnectedProvider = StreamProvider<bool>(
  (ref) => ref.watch(googleAuthProvider)?.watchConnected() ?? Stream.value(true),
);

/// The private `workpulse-sync` repo on the signed-in GitHub account, while
/// GitHub sync is on (Settings → Accounts); null in demo mode or signed out.
final githubSyncRepoProvider = Provider<GitHubSyncRepo?>((ref) {
  if (ref.watch(githubDemoProvider)) return null;
  if (!ref.watch(appSettingsProvider.select((s) => s.githubSync))) return null;
  // Another account → another repo.
  if (ref.watch(accountProvider.select((a) => a.value?.login)) == null) return null;
  return GitHubSyncRepo(ref.watch(githubClientProvider));
});

/// What this device sees in the GitHub sync repo, for Settings.
typedef GitHubSyncHealth = ({String repo, Set<String> files});

final githubSyncHealthProvider = FutureProvider.autoDispose<GitHubSyncHealth?>((ref) async {
  final repo = ref.watch(githubSyncRepoProvider);
  if (repo == null) return null;
  // Again after each vault check (a vault may have just arrived).
  ref.watch(vaultExistsProvider);
  final files = await repo.files();
  return (repo: await repo.fullName(), files: files);
});

/// Which vault rows both stores held at the last reconcile.
class _SettingsMirrorBase implements VaultMirrorBase {
  _SettingsMirrorBase(this._store);
  final SettingsStore _store;
  static const _key = 'vault.mirrorBase';

  @override
  Future<Map<String, Set<String>>> read() async {
    final j = await _store.read(_key);
    if (j is! Map) return {};
    return {
      for (final e in j.entries)
        if (e.value is List) '${e.key}': {for (final id in e.value as List) '$id'},
    };
  }

  @override
  Future<void> write(Map<String, Set<String>> base) =>
      _store.write(_key, {for (final e in base.entries) e.key: e.value.toList()});
}

/// Where the vault lives: the Google Sheet, the GitHub sync repo, or both
/// (kept in step); null in demo mode or with neither connected.
final vaultStoreProvider = Provider<VaultStore?>((ref) {
  final sheets = ref.watch(googleConnectedProvider).value == true
      ? ref.watch(sheetsVaultStoreProvider)
      : null;
  final repo = ref.watch(githubSyncRepoProvider);
  final github = repo == null ? null : GitHubVaultStore(repo);
  if (sheets != null && github != null) {
    return MirroredVaultStore(sheets, github, _SettingsMirrorBase(ref.watch(settingsStoreProvider)));
  }
  return sheets ?? github;
});

/// Why the vault isn't in step between Google and GitHub, if it isn't.
final vaultMirrorProblemProvider = Provider<String?>((ref) {
  ref.watch(vaultExistsProvider);
  final store = ref.watch(vaultStoreProvider);
  return store is MirroredVaultStore ? store.problem : null;
});

/// The vault Sheet; null in demo mode.
final sheetsVaultStoreProvider = Provider<SheetsVaultStore?>((ref) {
  final google = ref.watch(googleAuthProvider);
  if (google == null) return null;
  final settings = ref.watch(settingsStoreProvider);
  const key = 'vault.sheetId';
  return SheetsVaultStore(
    client: google.client,
    readSheetId: () async => await settings.read(key) as String?,
    writeSheetId: (id) => settings.write(key, id),
  );
});

final vaultRepoProvider = Provider<VaultRepo>((ref) {
  final sheets = ref.watch(sheetsVaultStoreProvider);
  if (sheets == null) return FakeVaultRepo(latency: ref.watch(demoLatencyProvider));
  // Reconnecting Google or GitHub (another account?) starts from a locked vault.
  return EncryptedVaultRepo(ref.watch(vaultStoreProvider) ?? sheets);
});

class _SecureSyncKeyStore implements SyncKeyStore {
  _SecureSyncKeyStore(this._store);
  final SecureStore _store;

  @override
  Future<String?> read() => _store.read(SecureKeys.vaultSyncKey);
  @override
  Future<void> write(String value) => _store.write(SecureKeys.vaultSyncKey, value);
  @override
  Future<void> delete() => _store.delete(SecureKeys.vaultSyncKey);
}

/// What synced notes and settings are sealed with: the sync key this device
/// kept after the vault was unlocked once (the demo vault seals itself).
final syncSealerProvider = Provider<SyncSealer>((ref) {
  final vault = ref.watch(vaultRepoProvider);
  if (vault is! EncryptedVaultRepo) return vault;
  final key = DeviceSyncKey(vault, _SecureSyncKeyStore(ref.watch(secureStoreProvider)));
  ref.onDispose(key.dispose);
  return key;
});

/// Whether the vault has somewhere to live: Google connected or GitHub sync on.
final vaultBackendProvider = Provider<bool>(
  (ref) => ref.watch(googleConnectedProvider).value == true || ref.watch(githubSyncRepoProvider) != null,
);

/// How often a device without a vault looks for one another device syncs.
final vaultRecheckProvider = Provider<Duration>((_) => const Duration(seconds: 30));

/// Whether a vault exists yet (false → passphrase setup). With GitHub sync on
/// it looks again every [vaultRecheckProvider] while there is none, so a vault
/// set up on another device shows up here without a restart.
final vaultExistsProvider = FutureProvider<bool>((ref) async {
  // Not "no vault" before the sign-ins are known: that is a passphrase setup
  // screen offered on a device whose vault is a few seconds away.
  if (!ref.watch(githubDemoProvider)) {
    try {
      await ref.watch(accountProvider.future);
      await ref.watch(googleConnectedProvider.future);
    } on Object {
      // Unreadable: taken as not signed in, as before.
    }
    if (!ref.mounted) return false;
  }
  if (!ref.watch(vaultBackendProvider)) return false;
  final r = await ref.watch(vaultRepoProvider).exists();
  if (!ref.mounted) return false;
  if (r case Ok(value: true)) return true;
  if (ref.read(githubSyncRepoProvider) != null) {
    final again = Timer(ref.read(vaultRecheckProvider), ref.invalidateSelf);
    ref.onDispose(again.cancel);
  }
  return switch (r) {
    Ok(:final value) => value,
    Err(:final error) => throw error,
  };
});

/// The vault Sheet in the browser, once it exists.
final vaultSheetUrlProvider = FutureProvider<Uri?>((ref) async {
  ref.watch(vaultExistsProvider);
  if (ref.watch(googleConnectedProvider).value != true) return null;
  return ref.watch(sheetsVaultStoreProvider)?.url();
});

final serverRepoProvider = Provider<ServerRepo>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeServerRepo()
      : DbServerRepo(ref.watch(databaseProvider), SshKeyScanner(), changes: ref.watch(configStateProvider)),
);

/// Pipelines (Deployments screen, Settings → Pipelines): on unless Settings
/// turns them off; a demo build (`WORKPULSE_DEMO`) always shows them.
final pipelinesEnabledProvider = Provider<bool>(
  (ref) =>
      ref.watch(capabilitiesProvider).hasLocalDeploy &&
      (kDemoBuild || ref.watch(appSettingsProvider.select((s) => s.pipelinesEnabled))),
);

final pipelineProjectStoreProvider = Provider<PipelineProjectStore>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakePipelineProjectStore()
      : DbPipelineProjectStore(ref.watch(databaseProvider), changes: ref.watch(configStateProvider)),
);

/// Each project's pipeline settings (only projects that have been toggled).
final pipelineProjectsProvider = StreamProvider<List<PipelineProject>>(
  (ref) => ref.watch(pipelineProjectStoreProvider).watch(),
);

/// The queue policy every runner host shares (Settings → Pipelines).
final pipelineQueueStoreProvider = Provider<PipelineQueueStore>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakePipelineQueueStore()
      : DbPipelineQueueStore(ref.watch(databaseProvider)),
);

/// Null until the user saves a queue policy.
final pipelineQueueSettingsProvider = StreamProvider<PipelineQueueSettings?>(
  (ref) => ref.watch(pipelineQueueStoreProvider).watch(),
);

/// Whether the app window is shown (not minimised or hidden); pollers slow
/// down while it isn't. Kept up to date by the shell.
class AppForeground extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool shown) => state = shown;
}

final appForegroundProvider = NotifierProvider<AppForeground, bool>(AppForeground.new);

/// Workflow runs and deployments of the projects with pipelines on: GitHub
/// Actions, or sample data in demo mode.
final ciProviderProvider = Provider<CiProvider>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeCiProvider(latency: ref.watch(demoLatencyProvider));
  final store = ref.watch(pipelineProjectStoreProvider);
  final hosts = ref.watch(runnerHostRepoProvider);
  final ci = GitHubActionsProvider(
    client: ref.watch(githubClientProvider),
    cache: ref.watch(apiCacheProvider),
    repoOf: (id) async =>
        (await store.watch().first).where((p) => p.projectId == id && p.enabled).firstOrNull?.repo,
    hosts: () => hosts.watchHosts().first,
    hostedAllowed: (id) async =>
        (await store.watch().first).where((p) => p.projectId == id).firstOrNull?.overflow is! NeverOverflow,
    journal: ref.watch(runtimeStoreProvider),
  );
  ci.foreground = ref.read(appForegroundProvider);
  ref.listen(appForegroundProvider, (_, shown) => ci.foreground = shown);
  ref.onDispose(ci.dispose);
  return ci;
});

/// Which vault entry feeds each variable of a local deploy.
final deploySecretBindingStoreProvider = Provider<DeploySecretBindingStore>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeDeploySecretBindingStore()
      : DbDeploySecretBindingStore(ref.watch(databaseProvider)),
);

/// A project's local deploy bindings (every environment).
final deploySecretBindingsProvider = StreamProvider.family<List<DeploySecretBinding>, String>(
  (ref, projectId) => ref.watch(deploySecretBindingStoreProvider).watch(projectId),
);

/// Reads a project's `.workpulse/deploy.yml`: from its default branch on
/// GitHub, else from its local clone.
final deployRecipeSourceProvider = Provider<DeployRecipeSource>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeDeployRecipeSource()
      : GitHubDeployRecipeSource(client: ref.watch(githubClientProvider), fallback: FileDeployRecipeSource()),
);

/// Deploys from this machine (Deploy dialog → This machine), recorded as
/// GitHub deployments. Created at startup (the shell reads it), which marks
/// deploys a previous session left running as failed.
final localDeployerProvider = Provider<LocalDeployer>((ref) {
  if (ref.watch(githubDemoProvider)) {
    return FakeLocalDeployer(
      latency: ref.watch(demoLatencyProvider),
      vault: ref.watch(vaultRepoProvider),
      bindings: ref.watch(deploySecretBindingStoreProvider),
    );
  }
  final registry = ref.watch(projectRegistryProvider);
  final deployer = GitLocalDeployer(
    client: ref.watch(githubClientProvider),
    db: ref.watch(databaseProvider),
    vault: ref.watch(vaultRepoProvider),
    bindings: ref.watch(deploySecretBindingStoreProvider),
    terminals: ref.watch(terminalLauncherProvider),
    project: (id) async => (await registry.watchProjects().first).where((p) => p.id == id).firstOrNull,
    ssh: ref.watch(sshConnectorProvider),
    servers: ref.watch(serverRepoProvider),
    onRecorded: (id) {
      if (ref.mounted) unawaited(ref.read(ciProviderProvider).refresh(id));
    },
  );
  unawaited(deployer.recover());
  return deployer;
});

/// The Release board's data for every linked repo (GitHub REST; sample
/// data in demo mode).
final releaseBoardSourceProvider = Provider<ReleaseBoardSource>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeReleaseBoardSource(latency: ref.watch(demoLatencyProvider));
  return GitHubReleaseBoardSource(
    client: ref.watch(githubClientProvider),
    cache: ref.watch(apiCacheProvider),
    publish: HttpPublishStatusSource(
      http: ref.watch(httpClientProvider),
      github: ref.watch(githubClientProvider),
      vault: ref.watch(vaultRepoProvider),
      bindings: ref.watch(deploySecretBindingStoreProvider),
    ),
  );
});

/// Prepare repo: proposes a recipe and opens a pull request with it.
final repoPreparerProvider = Provider<RepoPreparer>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeRepoPreparer(latency: ref.watch(demoLatencyProvider))
      : GitHubRepoPreparer(client: ref.watch(githubClientProvider)),
);

/// The runner hosts (added in Settings → Pipelines) and their `status.json`,
/// read over SSH while shown; sample hosts in demo mode.
final runnerHostRepoProvider = Provider<RunnerHostRepo>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeRunnerHostRepo(latency: ref.watch(demoLatencyProvider));
  final pipelines = ref.watch(pipelineProjectStoreProvider);
  final registry = ref.watch(projectRegistryProvider);
  final queue = ref.watch(pipelineQueueStoreProvider);
  final repo = SshRunnerHostRepo(
    db: ref.watch(databaseProvider),
    servers: ref.watch(serverRepoProvider),
    ssh: ref.watch(sshConnectorProvider),
    // Managing hosts (#51): the runner PAT in the vault, the repos a host serves, their visibility.
    vault: ref.watch(vaultRepoProvider),
    pipelineProjects: () => pipelines.watch().first,
    projects: () => registry.watchProjects().first,
    queueSettings: () => queue.watch().first,
  );
  repo.foreground = ref.read(appForegroundProvider);
  ref.listen(appForegroundProvider, (_, shown) => repo.foreground = shown);
  ref.onDispose(repo.dispose);
  return repo;
});

/// Where SSH session logs go when Settings → Servers → Log sessions is on.
String sshLogDir() => p.join(
  Platform.environment['XDG_DATA_HOME'] ?? p.join(Platform.environment['HOME'] ?? '', '.local', 'share'),
  'workpulse',
  'ssh-logs',
);

final sshConnectorProvider = Provider<SshConnector>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeSshConnector(latency: ref.watch(demoLatencyProvider));
  final hasPty = ref.watch(capabilitiesProvider).hasPty;
  final ssh = DartSsh2Connector(
    vault: ref.watch(vaultRepoProvider),
    logSessions: () => hasPty && ref.read(appSettingsProvider).sshSessionLog,
    logDir: sshLogDir(),
  );
  ref.onDispose(ssh.dispose);
  return ssh;
});

/// Server monitoring and maintenance over SSH (sample data in demo mode).
final serverOpsProvider = Provider<ServerOps>(
  (ref) =>
      ref.watch(githubDemoProvider) ? FakeServerOps() : SshServerOps(ssh: ref.watch(sshConnectorProvider)),
);

/// How often an open Servers page samples each server; zero (tests) samples once.
final serverPollIntervalProvider = Provider<Duration>(
  (ref) => ref.watch(resourceIntervalProvider) == Duration.zero ? Duration.zero : const Duration(seconds: 15),
);

final systemMonitorProvider = Provider<SystemMonitor>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeSystemMonitor();
  final engine = ref.watch(dockerEngineProvider);
  final docker = engine is DockerEngineClient && ref.watch(capabilitiesProvider).hasDocker ? engine : null;
  return ProcSystemMonitor(
    dockerMemory: docker?.runningMemory,
    dockerDisk: docker == null ? null : () async => (await docker.systemDf()).total,
    dockerRoot: docker?.dataRoot,
  );
});

DockerEngineClient? _localDocker(Ref ref) {
  final engine = ref.watch(dockerEngineProvider);
  return engine is DockerEngineClient && ref.watch(capabilitiesProvider).hasDocker ? engine : null;
}

/// The home folder ('/home/dev' in demo mode).
final homeDirProvider = Provider<String>(
  (ref) => ref.watch(githubDemoProvider) ? '/home/dev' : Platform.environment['HOME'] ?? '/',
);

/// Per-core load, processes, temperature and mounts; costlier than the
/// snapshot, so only read while [systemDetailsProvider] is watched.
final systemDetailsSourceProvider = Provider<SystemDetailsSource>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeSystemDetailsSource();
  return ProcDetailsSource(dockerProjects: _localDocker(ref)?.runningProjects);
});

final systemDetailsProvider = StreamProvider.autoDispose<SystemDetails>(
  (ref) => ref.watch(systemDetailsSourceProvider).watch(ref.watch(resourceIntervalProvider)),
);

/// The root helper (`pkexec` + `/usr/lib/workpulse/wp-system-helper`).
final privilegedHelperProvider = Provider<PrivilegedHelper>(
  (ref) => ref.watch(githubDemoProvider) ? FakePrivilegedHelper() : PkexecHelper(),
);

final diskScannerProvider = Provider<DiskScanner>(
  (ref) => ref.watch(githubDemoProvider) ? FakeDiskScanner() : DuDiskScanner(),
);

final diskCleanerProvider = Provider<DiskCleaner>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeDiskCleaner();
  final docker = _localDocker(ref);
  final data = Platform.environment['XDG_DATA_HOME'] ?? p.join(ref.watch(homeDirProvider), '.local', 'share');
  return FsDiskCleaner(
    home: ref.watch(homeDirProvider),
    protectedExtra: [p.join(data, 'workpulse'), p.join(data, 'dev.workpulse.workpulse')],
    dockerReclaimable: docker == null ? null : () async => (await docker.systemDf()).safeReclaimable,
    dockerPrune: docker?.pruneSafe,
    helper: ref.watch(privilegedHelperProvider),
    runningApps: runningProcessNames,
    mountsText: () => File('/proc/self/mounts').readAsString(),
    uid: currentUid,
  );
});

final cleanupOptionsProvider = Provider<CleanupOptions>((ref) {
  final s = ref.watch(appSettingsProvider);
  return CleanupOptions(
    workspaceRoots: s.workspaceRoots,
    staleBuildDays: s.system.staleBuildDays,
    journalCapMb: s.system.journalCapMb,
  );
});

/// Weekly safe cleanup (Settings › System); started by the shell.
final autoCleanProvider = Provider<void>((ref) {
  if (ref.watch(githubDemoProvider) || !ref.watch(capabilitiesProvider).hasSystemMonitor) return;
  const key = 'system.autoCleanLastRun';
  final store = ref.watch(settingsStoreProvider);
  final center = ref.watch(notificationCenterProvider);
  final scheduler = AutoCleanScheduler(
    cleaner: ref.watch(diskCleanerProvider),
    enabled: () => ref.read(appSettingsProvider).system.autoClean,
    weekday: () => ref.read(appSettingsProvider).system.autoCleanWeekday,
    hour: () => ref.read(appSettingsProvider).system.autoCleanHour,
    options: () => ref.read(cleanupOptionsProvider),
    readLastRun: () async => DateTime.tryParse('${await store.read(key) ?? ''}'),
    writeLastRun: (at) => store.write(key, at.toIso8601String()),
    post: center.post,
    lowBattery: () {
      final b = ref.read(resourcesProvider).value?.battery;
      return b != null &&
          b.discharging &&
          b.percent < ref.read(appSettingsProvider).system.batteryAlertPercent;
    },
  )..start();
  ref.onDispose(scheduler.dispose);
});

/// The last 30 minutes of snapshots (for sparklines and charts) and the
/// energy used since the app started.
class ResourceHistory {
  const ResourceHistory({this.samples = const [], this.systemWh = 0, this.cpuWh = 0, this.since});
  final List<ResourceSnapshot> samples;

  /// Whole-machine energy, counted while on battery.
  final double systemWh;

  /// CPU package energy (RAPL).
  final double cpuWh;
  final DateTime? since;
}

class ResourceHistoryController extends Notifier<ResourceHistory> {
  static const window = Duration(minutes: 30);
  late MetricHistory<ResourceSnapshot> _history;
  final _system = EnergyMeter();
  final _cpu = EnergyMeter();
  DateTime? _since;

  @override
  ResourceHistory build() {
    final every = ref.watch(resourceIntervalProvider);
    _history = every == Duration.zero ? MetricHistory(capacity: 360) : MetricHistory.window(window, every);
    ref.listen(resourcesProvider, (_, next) {
      if (next case AsyncData(:final value)) add(value);
    }, fireImmediately: true);
    return const ResourceHistory();
  }

  void add(ResourceSnapshot s) {
    _history.add(s);
    _since ??= s.at;
    final power = s.power;
    _system.add(power?.source == PowerSource.battery ? power?.watts : null, s.at);
    _cpu.add(power?.cpuWatts, s.at);
    state = ResourceHistory(
      samples: _history.values,
      systemWh: _system.wattHours,
      cpuWh: _cpu.wattHours,
      since: _since,
    );
  }
}

final resourceHistoryProvider = NotifierProvider<ResourceHistoryController, ResourceHistory>(
  ResourceHistoryController.new,
);

/// Pop-ups: the desktop's notification service, or Android's tray. Null in
/// demo mode.
final desktopNotifierProvider = Provider<DesktopNotifier?>(
  (ref) =>
      ref.watch(githubDemoProvider) ||
          (!ref.watch(capabilitiesProvider).hasWindowControls && !Platform.isAndroid)
      ? null
      : LocalDesktopNotifier(),
);

/// Asks Android 13+ for the notification permission; true when granted (or
/// not needed). Always true off Android.
final notificationPermissionProvider = Provider<Future<bool> Function()>((ref) {
  final n = ref.watch(desktopNotifierProvider);
  return () async => !Platform.isAndroid || n is! LocalDesktopNotifier || await n.requestPermission();
});

final notificationCenterProvider = Provider<NotificationCenter>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeNotificationCenter();
  return DbNotificationCenter(
    ref.watch(databaseProvider),
    policy: () => ref.read(appSettingsProvider).notificationPolicy,
    desktop: ref.watch(desktopNotifierProvider),
  );
});

/// Feeds the bell from PR and board polls, the outbox, notes sync, Docker
/// events and the resource meter. Off in demo mode (the bell has samples).
final notificationSourcesProvider = Provider<void>((ref) {
  if (ref.watch(githubDemoProvider)) return;
  final board = ref.watch(boardRepoProvider);
  final sources = NotificationSources(
    center: ref.watch(notificationCenterProvider),
    me: () => ref.read(accountProvider).value?.login,
    diskWarnPercent: () => ref.read(appSettingsProvider).diskWarnPercent,
    batteryAlertPercent: () => ref.read(appSettingsProvider).system.batteryAlertPercent,
    ignoredMounts: () => ref.read(appSettingsProvider).system.ignoredMounts,
    boardChanges: board.changes(),
    syncFailures: board.syncFailures(),
    dockerEvents: ref.watch(capabilitiesProvider).hasDocker ? ref.watch(dockerEngineProvider).events() : null,
    baselines: ref.watch(settingsStoreProvider),
  );
  ref.onDispose(sources.dispose);
  ref.listen(pullsProvider, (_, next) {
    if (next case AsyncData(:final value)) unawaited(sources.onPulls(value));
  });
  // The resource meter reads this machine's /proc, /sys and Docker; every
  // mounted disk is checked every five minutes.
  if (ref.watch(capabilitiesProvider).hasSystemMonitor) {
    ref.listen(resourcesProvider, (_, next) {
      if (next case AsyncData(:final value)) sources.onResources(value);
    });
    final mounts = ProcDetailsSource();
    Future<void> checkMounts() async => sources.onMounts(await mounts.mounts());
    unawaited(checkMounts());
    final timer = Timer.periodic(const Duration(minutes: 5), (_) => unawaited(checkMounts()));
    ref.onDispose(timer.cancel);
  }
  ref.listen(notesSyncStatusProvider, (_, next) {
    if (next case AsyncData(:final value)) sources.onNotes(value);
  });
  ref.listen(latestReleaseProvider, (_, next) {
    final store = ref.read(settingsStoreProvider);
    if (next case AsyncData(:final value)) {
      unawaited(
        sources.onRelease(
          value,
          current: ref.read(updaterProvider).currentVersion,
          dismissed: ref.read(dismissedUpdateProvider),
          notified: () async => switch (await store.read(_notifiedUpdateKey)) {
            final String v => v,
            _ => null,
          },
          markNotified: (v) => store.write(_notifiedUpdateKey, v),
        ),
      );
    }
  }, fireImmediately: true);
});

/// Pipeline notifications for the projects with pipelines on, while
/// pipelines and their notification category are on (off: nothing is
/// watched, and turning it back on starts from a fresh first snapshot).
final pipelineNotificationsProvider = Provider<void>((ref) {
  if (ref.watch(githubDemoProvider) || !ref.watch(capabilitiesProvider).hasLocalDeploy) return;
  final feed = PipelineNotifications(
    center: ref.watch(notificationCenterProvider),
    ci: ref.watch(ciProviderProvider),
    hostRepo: ref.watch(runnerHostRepoProvider),
    queueWait: () => Duration(minutes: ref.read(appSettingsProvider).queueWaitMinutes),
  );
  ref.onDispose(feed.dispose);
  feed.live = ref.read(appForegroundProvider);
  ref.listen(appForegroundProvider, (_, shown) => feed.live = shown);
  bool on() {
    final s = ref.read(appSettingsProvider);
    return s.pipelinesEnabled && s.notifies(NotificationCategory.pipelines);
  }

  void apply() => feed.setProjects(on() ? ref.read(pipelineProjectsProvider).value ?? const [] : const []);
  ref.listen(
    appSettingsProvider.select((s) => s.pipelinesEnabled && s.notifies(NotificationCategory.pipelines)),
    (_, _) => apply(),
  );
  ref.listen(pipelineProjectsProvider, (_, _) => apply(), fireImmediately: true);
});

/// The last release version announced in the bell / on the desktop.
const _notifiedUpdateKey = 'update.notified';

final updaterProvider = Provider<Updater>(
  (ref) => ref.watch(githubDemoProvider)
      ? FakeUpdater()
      : GitHubUpdater(
          http: ref.watch(httpClientProvider),
          // The repository is private: releases are read with the sign-in token.
          token: () => ref.read(secureStoreProvider).read(SecureKeys.githubToken),
        ),
);

/// Opt-in crash reports as GitHub issues; `main` overrides it with the
/// instance its error hooks use.
final crashReporterProvider = Provider<CrashReporter>((_) => CrashReporter(release: kAppVersion));

/// Project (in [kReleaseRepo]'s owner) whose Backlog gets new crash issues.
const kCrashProjectNumber = 10;

/// Keeps crash reports on or off with Settings → Privacy → Send crash
/// reports, files them with the GitHub sign-in, and sends what is pending
/// after signing in.
final crashReportingSyncProvider = Provider<void>((ref) {
  final reporter = ref.watch(crashReporterProvider);
  final [owner, repo] = kReleaseRepo.split('/');
  reporter.filer = ref.watch(githubDemoProvider)
      ? null
      : GitHubCrashFiler(
          ref.watch(githubClientProvider),
          owner: owner,
          repo: repo,
          projectNumber: kCrashProjectNumber,
        );
  ref.listen(accountProvider.select((a) => a.value?.login), (_, login) {
    if (login != null) unawaited(reporter.flush());
  });
  unawaited(
    ref.read(appSettingsProvider.notifier).restored.then((_) {
      if (ref.mounted) unawaited(reporter.setEnabled(ref.read(appSettingsProvider).crashReports));
    }),
  );
  ref.listen(appSettingsProvider.select((s) => s.crashReports), (_, on) => reporter.setEnabled(on));
});

/// How often GitHub Releases is checked after the startup check.
final updateCheckIntervalProvider = Provider<Duration>((_) => const Duration(hours: 1));

/// How often a pending re-check looks at the wall clock. Dart timers stop
/// while the machine sleeps, so one long timer could miss a day or more.
final updateCheckTickProvider = Provider<Duration>((_) => const Duration(minutes: 1));

final _driftNotesProvider = Provider<DriftNotesRepo?>((ref) {
  if (ref.watch(githubDemoProvider)) return null;
  final repo = DriftNotesRepo(ref.watch(databaseProvider));
  ref.onDispose(repo.dispose);
  return repo;
});

final notesRepoProvider = Provider<NotesRepo>((ref) => ref.watch(_driftNotesProvider) ?? FakeNotesRepo());

/// Whether Google is connected with the `drive.appdata` scope (Drive sync).
final _driveSyncProvider = FutureProvider<bool>((ref) async {
  final google = ref.watch(googleAuthProvider);
  if (google == null || ref.watch(googleConnectedProvider).value != true) return false;
  return google.hasScope(GoogleAuth.driveAppData);
});

/// What to say while the vault keeps the GitHub copy shut.
String _githubLocked(Ref ref, String what) => ref.read(vaultExistsProvider).value == false
    ? 'Set up the vault to sync $what through GitHub'
    : 'Unlock the vault once on this device to sync $what through GitHub';

/// A stream that fires on [changes] and whenever the sync key arrives.
Stream<void> _changesOrUnlock(Stream<void> changes, SyncSealer vault) {
  final out = StreamController<void>.broadcast();
  final subs = [changes.listen(out.add), vault.watchUnlocked().where((u) => u).listen((_) => out.add(null))];
  out.onCancel = () {
    for (final s in subs) {
      unawaited(s.cancel());
    }
  };
  return out.stream;
}

/// Syncs notes through Drive's appDataFolder (Google connected with the
/// `drive.appdata` scope) and the GitHub sync repo (sealed with the vault key);
/// null when neither is there.
final notesSyncSchedulerProvider = FutureProvider<NotesSyncScheduler?>((ref) async {
  final local = ref.watch(_driftNotesProvider);
  if (local == null) return null;
  final google = ref.watch(googleAuthProvider);
  final drive = await ref.watch(_driveSyncProvider.future);
  if (!ref.mounted) return null;
  final repo = ref.watch(githubSyncRepoProvider);
  final vault = ref.watch(syncSealerProvider);
  final sides = <(String, NotesSyncRemote)>[
    if (drive && google != null) ('Google Drive', DriveNotesRemote(google.client)),
    if (repo != null) ('GitHub', GitHubNotesRemote(repo, vault, locked: () => _githubLocked(ref, 'notes'))),
  ];
  if (sides.isEmpty) return null;
  final scheduler = NotesSyncScheduler(
    NotesSync(local, MultiNotesRemote(sides)),
    localChanges: repo == null ? local.changes : _changesOrUnlock(local.changes, vault),
  );
  ref.onDispose(scheduler.dispose);
  unawaited(scheduler.syncNow());
  return scheduler;
});

/// What the Notes screen says about sync.
final notesSyncStatusProvider = StreamProvider<NotesSyncStatus>((ref) {
  if (ref.watch(githubDemoProvider)) {
    return Stream.value(const NotesSyncOff('Demo notes stay on this device'));
  }
  return switch (ref.watch(notesSyncSchedulerProvider)) {
    AsyncData(value: final s?) => s.status.stream,
    AsyncData() => Stream.value(
      ref.watch(googleConnectedProvider).value == true
          ? const NotesSyncOff('Reconnect Google in Settings → Accounts to allow notes sync')
          : const NotesSyncOff('Turn on GitHub sync or connect Google in Settings → Accounts to sync notes'),
    ),
    AsyncError(:final error) => Stream.value(NotesSyncError('$error')),
    _ => Stream.value(const NotesSyncing()),
  };
});

// ---------------------------------------------------------------------------
// Config sync: server profiles, linked repos and pipeline settings, sealed
// with the vault key, through Drive's appDataFolder.

/// When each synced setting changed; null in demo mode (nothing syncs).
final configStateProvider = Provider<DriftConfigState?>((ref) {
  if (ref.watch(githubDemoProvider)) return null;
  final state = DriftConfigState(ref.watch(databaseProvider));
  ref.onDispose(state.dispose);
  return state;
});

/// Runs config sync through Drive (Google connected with the `drive.appdata`
/// scope) and the GitHub sync repo; null when neither is there. It waits while
/// the vault is locked.
final configSyncSchedulerProvider = FutureProvider<ConfigSyncScheduler?>((ref) async {
  final state = ref.watch(configStateProvider);
  final google = ref.watch(googleAuthProvider);
  final registry = ref.watch(githubRegistryProvider);
  if (state == null || registry == null) return null;
  final drive = await ref.watch(_driveSyncProvider.future);
  if (!ref.mounted) return null;
  final repo = ref.watch(githubSyncRepoProvider);
  final vault = ref.watch(syncSealerProvider);
  final local = DriftConfigSyncLocal(ref.watch(databaseProvider), state, registry);
  final sides = <(String, ConfigSyncRemote)>[
    if (drive && google != null) ('Google Drive', DriveConfigRemote(google.client)),
    if (repo != null) ('GitHub', GitHubConfigRemote(repo)),
  ];
  if (sides.isEmpty) return null;
  final scheduler = ConfigSyncScheduler(
    ConfigSync(local, sides.length == 1 ? sides.single.$2 : MultiConfigRemote(sides, vault), vault),
    localChanges: state.edits,
    vaultUnlocked: vault.watchUnlocked(),
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});

/// What Settings says about config sync.
final configSyncStatusProvider = StreamProvider<ConfigSyncStatus>((ref) {
  if (ref.watch(githubDemoProvider)) {
    return Stream.value(const ConfigSyncOff('Demo settings stay on this device'));
  }
  if (!ref.watch(vaultBackendProvider)) {
    return Stream.value(
      const ConfigSyncOff('Turn on GitHub sync or connect Google to sync them between your devices'),
    );
  }
  if (ref.watch(vaultExistsProvider).value == false) {
    return Stream.value(const ConfigSyncOff('Set up the vault to sync them between your devices'));
  }
  return switch (ref.watch(configSyncSchedulerProvider)) {
    AsyncData(value: final s?) => s.status.stream,
    AsyncData() => Stream.value(
      const ConfigSyncOff('Turn on GitHub sync or reconnect Google to allow settings sync'),
    ),
    AsyncError(:final error) => Stream.value(ConfigSyncFailed('$error')),
    _ => Stream.value(const ConfigSyncing()),
  };
});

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

/// Stopped containers of every compose project (linked or not), live.
final stoppedContainersProvider = StreamProvider<List<ContainerInfo>>(
  (ref) => ref.watch(dockerEngineProvider).watchStopped(),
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

/// The newest release above the running version: checked at startup, then
/// hourly by the wall clock (so a laptop that slept catches up when it
/// wakes), or after 30 minutes when a check fails (real updater only; the
/// fake never re-checks).
final latestReleaseProvider = FutureProvider<Release?>((ref) async {
  final updater = ref.watch(updaterProvider);
  // Re-check after signing in or out: the token decides what GitHub shows.
  ref.watch(accountProvider.select((a) => a.value?.login));
  final prerelease = ref.watch(appSettingsProvider.select((s) => s.includePrereleases));
  final real = updater is GitHubUpdater;
  final interval = ref.watch(updateCheckIntervalProvider);
  final tick = ref.watch(updateCheckTickProvider);
  void recheckIn(Duration d) {
    // The provider may have been rebuilt (sign-in, settings) while the check
    // was in flight: a timer started now could never be cancelled.
    if (!real || !ref.mounted) return;
    final due = DateTime.now().add(d);
    final timer = Timer.periodic(d < tick ? d : tick, (t) {
      if (DateTime.now().isBefore(due)) return;
      t.cancel();
      if (ref.mounted) ref.invalidateSelf();
    });
    ref.onDispose(timer.cancel);
  }

  final Release? r;
  try {
    r = await updater.latest(prerelease: prerelease);
  } catch (_) {
    // A failed check would otherwise hide an update until tomorrow.
    recheckIn(interval < const Duration(minutes: 30) ? interval : const Duration(minutes: 30));
    rethrow;
  }
  recheckIn(interval);
  if (ref.mounted) ref.read(lastUpdateCheckProvider.notifier).checked();
  return r;
  // No automatic retry: the re-check timer and "Try again" cover a failed check.
}, retry: (_, _) => null);

/// When the last update check succeeded (Settings → Updates shows it).
class LastUpdateCheck extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void checked() => state = DateTime.now();
}

final lastUpdateCheckProvider = NotifierProvider<LastUpdateCheck, DateTime?>(LastUpdateCheck.new);

/// The project whose board (and vault tab, terminal, …) is in focus.
/// The project the board, terminal, notes… show. Picked in the title bar or
/// the sidebar, and remembered across restarts.
class SelectedProject extends Notifier<String> {
  static const key = 'project.selected';

  /// The project saved last run, until the projects list confirms it exists
  /// (or the user picks another one first).
  String? _saved;

  @override
  String build() {
    _saved = null;
    // Keep the selection valid as projects are linked or removed.
    ref.listen(projectsProvider, (_, next) => _settle(next.value));
    unawaited(
      ref.watch(settingsStoreProvider).read(key).then((v) {
        if (!ref.mounted || v is! String) return;
        _saved = v;
        _settle(ref.read(projectsProvider).value);
      }),
    );
    return ref.read(projectsProvider).value?.firstOrNull?.id ??
        (ref.read(githubDemoProvider) ? Seed.nestofar.id : '');
  }

  void _settle(List<Project>? projects) {
    final ids = projects?.map((p) => p.id).toList() ?? const <String>[];
    final saved = _saved;
    if (saved != null && ids.contains(saved)) {
      _saved = null;
      state = saved;
    } else if (ids.isNotEmpty && !ids.contains(state)) {
      state = ids.first;
    }
  }

  void select(String projectId) {
    _saved = null;
    state = projectId;
    unawaited(ref.read(settingsStoreProvider).write(key, projectId));
  }
}

final selectedProjectProvider = NotifierProvider<SelectedProject, String>(SelectedProject.new);

/// The update version the user dismissed from the sidebar card; the card
/// comes back for the next version. Kept in settings across restarts.
class DismissedUpdate extends Notifier<String?> {
  static const key = 'update.dismissed';

  @override
  String? build() {
    final store = ref.watch(settingsStoreProvider);
    unawaited(
      store.read(key).then((v) {
        if (ref.mounted && v is String && state == null) state = v;
      }),
    );
    return null;
  }

  void dismiss(String version) {
    state = version;
    unawaited(ref.read(settingsStoreProvider).write(key, version));
  }

  /// Shows a dismissed update again (the user checked by hand).
  void undismiss() {
    if (state == null) return;
    state = null;
    unawaited(ref.read(settingsStoreProvider).write(key, null));
  }
}

final dismissedUpdateProvider = NotifierProvider<DismissedUpdate, String?>(DismissedUpdate.new);

// --- Agents (beta, #93, #94) ---------------------------------------------------
// Real adapters: the user's Claude Code CLI, drift tables, git worktrees,
// Ollama when present. Demo mode (and widget tests) keep the fakes.

/// Agents (beta): off unless turned on in Settings → Updates → Preview features.
final agentsEnabledProvider = Provider<bool>(
  (ref) =>
      ref.watch(capabilitiesProvider).hasLocalAgents &&
      ref.watch(appSettingsProvider.select((s) => s.agentsEnabled)),
);

/// Low-priority launching (`setsid`, `nice`, `ionice`) where installed.
final commandWrapperProvider = Provider<CommandWrapper>((_) => CommandWrapper.detect());

/// Coding slots, one heavy job at a time, low-RAM and battery pauses.
final resourceGovernorProvider = Provider<ResourceGovernor>((ref) {
  final governor = ResourceGovernor(
    concurrency: () => ref.read(appSettingsProvider).agentConcurrency,
    pauseLowRam: () => ref.read(appSettingsProvider).agentPauseLowRam,
    pauseOnBattery: () => ref.read(appSettingsProvider).agentPauseOnBattery,
    pauseHighCpu: () => ref.read(appSettingsProvider).system.pauseAgentsHighCpu,
    resources: ref.watch(githubDemoProvider)
        ? null
        : ref.watch(systemMonitorProvider).watch(const Duration(seconds: 15)),
  );
  ref.onDispose(governor.dispose);
  return governor;
});

final agentRuntimeProvider = Provider<AgentRuntime>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentRuntime(latency: ref.watch(demoLatencyProvider));
  return ClaudeCliRuntime(wrap: ref.watch(commandWrapperProvider));
});

/// Ollama when it runs, else the same request to Haiku through Claude Code.
final localModelProvider = Provider<LocalModel>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeLocalModel(isAvailable: true);
  return FallbackLocalModel(
    local: OllamaLocalModel(
      model: () => ref.read(appSettingsProvider).agentLocalModel,
      governor: ref.watch(resourceGovernorProvider),
    ),
    runtime: ref.watch(agentRuntimeProvider),
  );
});

final lessonStoreProvider = Provider<LessonStore>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeLessonStore(latency: ref.watch(demoLatencyProvider));
  return DbLessonStore(ref.watch(databaseProvider));
});

/// Runs in drift. Created at startup reads, which also recovers runs a
/// previous session left mid-step (resume, or blocked when the worktree is gone).
final agentRunRepoProvider = Provider<AgentRunRepo>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentRunRepo(latency: ref.watch(demoLatencyProvider));
  final repo = DbAgentRunRepo(ref.watch(databaseProvider));
  final workspace = ref.watch(agentWorkspaceProvider);
  unawaited(
    recoverAgentRuns(
      runs: repo,
      engine: const WorkflowEngine(),
      worktreeExists: (run) =>
          workspace is! GitAgentWorkspace || workspace.exists(workspace.pathFor(run.repo!, run.branch!)),
    ),
  );
  return repo;
});

final agentWorkspaceProvider = Provider<AgentWorkspace>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentWorkspace(latency: ref.watch(demoLatencyProvider));
  final registry = ref.watch(projectRegistryProvider);
  final home = Platform.environment['HOME'] ?? '';
  return GitAgentWorkspace(
    clonePath: (repo) async {
      final local = (await registry.watchProjects().first)
          .where((p) => p.repo?.fullName == repo.fullName)
          .firstOrNull
          ?.localPath;
      if (local == null || local.trim().isEmpty) return null;
      return local == '~' || local.startsWith('~/') ? home + local.substring(1) : local;
    },
    checks: ChecksRunner(
      governor: ref.watch(resourceGovernorProvider),
      wrap: ref.watch(commandWrapperProvider),
    ),
  );
});

final agentChatRepoProvider = Provider<AgentChatRepo>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentChatRepo(latency: ref.watch(demoLatencyProvider));
  return DbAgentChatRepo(ref.watch(databaseProvider));
});

/// Every role: built-in, then the user's custom ones.
final agentRoleListProvider = Provider<List<AgentRole>>(
  (ref) => [...builtInRoles, ...ref.watch(appSettingsProvider.select((s) => s.agentCustomRoles))],
);

/// Runs one workflow step for real (the loop decides when).
final agentStepRunnerProvider = Provider<AgentStepRunner>((ref) {
  AgentRole? roleOf(String id) => roleById(id, roles: ref.read(agentRoleListProvider));
  return AgentStepRunner(
    runtime: ref.watch(agentRuntimeProvider),
    runs: ref.watch(agentRunRepoProvider),
    workspace: ref.watch(agentWorkspaceProvider),
    lessons: ref.watch(lessonStoreProvider),
    governor: ref.watch(resourceGovernorProvider),
    settingsFor: (id) => ref.read(appSettingsProvider).agentSettingsFor(id),
    modelFor: (roleId) =>
        ref.read(appSettingsProvider).agentModels[roleId] ?? roleOf(roleId)?.defaultModel ?? ModelTier.sonnet,
    roleOf: roleOf,
    checkTools: (dir) => checkTools(checkCommands(dir)),
  );
});

/// Pushes agent branches and opens their PRs (the app does it, never the agent).
final agentPublisherProvider = Provider<AgentPublisher>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentPublisher();
  return GitAgentPublisher(client: ref.watch(githubClientProvider));
});

final lessonCaptureProvider = Provider<LessonCapture>(
  (ref) => LessonCapture(model: ref.watch(localModelProvider), lessons: ref.watch(lessonStoreProvider)),
);

/// The agent run loop. Started by the shell once Agents (beta) is on; a
/// record-only fake in demo mode and tests.
final agentLoopProvider = Provider<AgentLoop>((ref) {
  if (ref.watch(githubDemoProvider)) return FakeAgentLoop();
  final lessons = ref.watch(lessonStoreProvider);
  final loop = AgentScheduler(
    runs: ref.watch(agentRunRepoProvider),
    chats: ref.watch(agentChatRepoProvider),
    board: ref.watch(boardRepoProvider),
    steps: ref.watch(agentStepRunnerProvider),
    workspace: ref.watch(agentWorkspaceProvider),
    publisher: ref.watch(agentPublisherProvider),
    localModel: ref.watch(localModelProvider),
    lessons: ref.watch(lessonCaptureProvider),
    lessonStore: lessons,
    notify: (n) => ref.read(notificationCenterProvider).post(n),
    settingsFor: (id) => ref.read(appSettingsProvider).agentSettingsFor(id),
    autoPickProjects: () => [
      for (final e in ref.read(appSettingsProvider).agentProjects.entries)
        if (e.value.autoPick) e.key,
    ],
    enabled: () => ref.read(appSettingsProvider).agentsEnabled,
  )..start();
  if (lessons is DbLessonStore) unawaited(lessons.archiveExpired());
  ref.onDispose(loop.dispose);
  return loop;
});

/// A run's live output (run drawer).
final agentRunLogProvider = StreamProvider.family<List<RunLogLine>, String>(
  (ref, runId) => ref.watch(agentRunRepoProvider).watchLog(runId),
);

/// Runs that are not finished, every project.
final agentRunsProvider = StreamProvider<List<AgentRun>>(
  (ref) => ref.watch(agentRunRepoProvider).watchActive(),
);

/// Runs stopped at a gate: the Agents sidebar badge.
final agentRunsWaitingProvider = Provider<int>(
  (ref) => (ref.watch(agentRunsProvider).value ?? const <AgentRun>[])
      .where((r) => r.status == AgentRunStatus.waiting)
      .length,
);

final lessonsProvider = StreamProvider<List<Lesson>>((ref) => ref.watch(lessonStoreProvider).watch());

final agentThreadsProvider = StreamProvider<List<AgentThread>>(
  (ref) => ref.watch(agentChatRepoProvider).watchThreads(),
);

final agentMessagesProvider = StreamProvider.family<List<AgentMessage>, String>(
  (ref, threadId) => ref.watch(agentChatRepoProvider).watchMessages(threadId),
);

/// Where `claude` is and whether it is signed in.
final cliInfoProvider = FutureProvider<AppResult<CliInfo>>((ref) => ref.watch(agentRuntimeProvider).detect());

final localModelAvailableProvider = FutureProvider<bool>((ref) => ref.watch(localModelProvider).available());

/// The phone's Deployments screen (runs of synced pipeline projects): on a
/// device without local deploys, once any pipeline project has synced.
final phoneDeploymentsProvider = Provider<bool>(
  (ref) =>
      !ref.watch(capabilitiesProvider).hasLocalDeploy &&
      (ref.watch(pipelineProjectsProvider).value ?? const <PipelineProject>[]).any((p) => p.enabled),
);

/// The phone's Chats screen (desktop agents through the relay).
final phoneChatsProvider = Provider<bool>((ref) => !ref.watch(capabilitiesProvider).hasLocalAgents);

/// Fingerprint, face or screen lock; null where the device has none to offer
/// (desktop), so callers skip the check there.
final deviceAuthProvider = Provider<DeviceAuth?>((ref) {
  return Platform.isAndroid ? LocalDeviceAuth() : null;
});

/// Android's secure window flag and sensitive copies (no-ops elsewhere).
final androidWindowProvider = Provider<AndroidWindow>((ref) => AndroidWindow(enabled: Platform.isAndroid));
