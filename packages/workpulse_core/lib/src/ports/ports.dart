import 'dart:typed_data';

import '../agents/workflow_engine.dart';
import '../crypto/crypto_box.dart';
import '../failures.dart';
import '../hosted/manifest.dart';
import '../hosted/models.dart';
import '../models/agents.dart';
import '../models/cleanup.dart';
import '../models/deploy_board.dart';
import '../models/docker.dart';
import '../models/github.dart';
import '../models/local.dart';
import '../models/notes.dart';
import '../models/notification.dart';
import '../models/pipelines.dart';
import '../models/project.dart';
import '../models/release.dart';
import '../models/servers.dart';
import '../models/system.dart';
import '../servers/server_ops.dart';
import '../models/vault.dart';
import '../pipelines/pipeline_settings.dart';
import '../pipelines/repo_prepare.dart';
import '../sync/board_sync.dart';
import '../sync/outbox.dart';
import '../update/release_assets.dart';

/// Sign in with GitHub (OAuth device flow, or a personal access token).
abstract interface class GitHubAuth {
  Stream<GitHubAccount?> watchAccount();
  Future<AppResult<DeviceCode>> startDeviceFlow();

  /// Polls until the user approves, the code expires, or [DeviceCode.expiresAt].
  Future<AppResult<GitHubAccount>> completeDeviceFlow(DeviceCode code);

  /// Stops polling for [code]; a later approval on github.com is ignored.
  void cancelDeviceFlow(DeviceCode code);
  Future<AppResult<GitHubAccount>> signInWithToken(String token);
  Future<void> signOut();
}

/// The projects WorkPulse knows about (repo + board + local folder).
abstract interface class ProjectRegistry {
  Stream<List<Project>> watchProjects();

  /// Shows [projectId] as [name]; null or blank goes back to the repo name.
  /// The id (vault tab, compose project) stays the same.
  Future<void> rename(String projectId, String? name);

  /// Shows [projectIds] as one project called [name] (sharing a board);
  /// a null [name] splits them back into separate projects.
  Future<void> setGroup(List<String> projectIds, String? name);
}

/// The folders on this machine that may hold projects.
abstract interface class WorkspaceSource {
  /// Compose folders and repo roots under [roots].
  Future<List<LocalFolder>> scan(List<String> roots);

  /// One folder chosen by the user; null when it is not a directory.
  Future<LocalFolder?> inspect(String path);

  /// What Docker already knows about compose projects; null when it can't say.
  Future<ComposeEvidence?> composeEvidence();
}

/// A Projects (v2) board, read by polling and written through an outbox:
/// writes show at once (optimistic), are queued while offline, and are sent
/// in order with back-off. A card whose change keeps failing shows
/// [SyncState.failed] until [retrySync].
abstract interface class GitHubBoardRepo {
  /// Cached board with queued local changes applied, refreshed by polling.
  Stream<Board> watchBoard(String projectId);
  Future<AppResult<void>> refresh(String projectId);

  /// Sets the card's Status and, with [position], its place in the board's
  /// manual order (drag to reorder).
  Future<AppResult<void>> moveItem(
    String projectId,
    String itemId,
    String toStatusOptionId, {
    CardPosition? position,
  });

  /// Returns the created item once GitHub confirms it, or the queued local
  /// item (`number` null, [BoardItem.isLocal]) if GitHub can't be reached yet.
  /// [Err] with GitHub's reason when it refuses; nothing stays queued then.
  Future<AppResult<BoardItem>> createIssue(String projectId, NewTask task);
  Future<AppResult<BoardItem>> createDraft(String projectId, NewTask task);
  Future<AppResult<BoardItem>> convertDraft(String projectId, String itemId);
  Future<AppResult<void>> updateItem(String projectId, String itemId, TaskPatch patch);

  /// Sends the card's failed changes again (the card's Retry).
  Future<AppResult<void>> retrySync(String projectId, String itemId);

  /// What changed on GitHub between polls (not our own writes). Task 14
  /// turns these into notifications.
  Stream<BoardChange> changes();

  /// A queued change was dropped because GitHub's copy was newer.
  Stream<SyncConflict> conflicts();

  /// A queued change gave up after its automatic retries (waits for Retry).
  Stream<OutboxOp> syncFailures();
}

abstract interface class PullRepo {
  /// Every matching PR across linked repos (filtering happens in the caller).
  Stream<List<PullRequest>> watch();

  /// Fetches the list from GitHub now (Sync now).
  Future<AppResult<void>> refresh();

  /// Merges [pr] into its base branch. Fails with GitHub's reason (not
  /// mergeable, checks or reviews required, …).
  Future<AppResult<void>> merge(PullRequest pr, MergeMethod method);

  /// Deletes the PR's head branch (same-repo branches only).
  Future<AppResult<void>> deleteBranch(PullRequest pr);

  /// How far [pr]'s branch is behind its base.
  Future<AppResult<BranchStatus>> branchStatus(PullRequest pr);

  /// Brings [pr]'s branch up to date with its base. GitHub refuses when the
  /// branch moved since [PullRequest.headRefOid] was read.
  Future<AppResult<void>> updateBranch(PullRequest pr, BranchUpdateMethod method);
}

abstract interface class DockerEngine {
  Stream<List<ContainerInfo>> watchProject(String composeProject);

  /// Compose project names that currently have running containers.
  Stream<Set<String>> watchRunningProjects();
  Stream<DockerEvent> events();
  Future<DiskUsage> systemDf();
  Future<AppResult<void>> restart(String containerId);

  /// The last [tail] log lines, then new lines as they arrive.
  Stream<String> logs(String containerId, {int tail = 200});
  Future<AppResult<void>> stop(String containerId);

  /// Removes one kind of unused data. Returns bytes freed.
  Future<AppResult<int>> prune(PruneTarget target);

  /// Prunes unused images, build cache and stopped containers. Returns bytes freed.
  Future<AppResult<int>> pruneSafe();

  /// Removes one volume (reviewed by the user). Fails while a container uses it.
  Future<AppResult<void>> removeVolume(String name);

  /// Stopped containers ([ContainerInfo.isStopped]) of every compose project,
  /// linked in WorkPulse or not. Plain `docker run` containers are left out.
  Stream<List<ContainerInfo>> watchStopped();

  /// `docker rm`: removes one stopped container. Its volumes are kept.
  /// Fails while the container is running.
  Future<AppResult<void>> remove(String containerId);
}

abstract interface class ComposeRunner {
  Future<AppResult<void>> up(Project project);
  Future<AppResult<void>> down(Project project);
  Stream<String> get output;
}

abstract interface class ProjectSwitcher {
  Stream<SwitchState> get state;
  SwitchState get current;
  Future<AppResult<void>> activate(Project next);
  Future<AppResult<void>> stopActive();

  /// Stops the containers of every running compose project except the active one.
  Future<AppResult<void>> stopOthers();
}

/// Small key → value store that survives restarts (the `runtime_state` table).
abstract interface class RuntimeStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Exit code of a session whose connection dropped (not a normal exit).
const kConnectionLost = -255;

abstract interface class TerminalSession {
  Stream<Uint8List> get output;
  Future<int> get exitCode;
  void write(Uint8List input);
  void resize(int cols, int rows);
  Future<void> close();
}

enum TerminalKind { host, container, ssh }

abstract interface class TerminalLauncher {
  Future<AppResult<TerminalSession>> hostShell({String? workingDirectory});

  /// Runs [executable] with [arguments] on a terminal (not a shell the user
  /// types into). [environment] is added to WorkPulse's own.
  Future<AppResult<TerminalSession>> command(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String> environment = const {},
  });
  Future<AppResult<TerminalSession>> containerShell(String containerId);
}

/// What sync seals its files with (notes, settings): the vault itself, or
/// the device sync key kept after the vault was unlocked once.
abstract interface class SyncSealer {
  Stream<bool> watchUnlocked();
  bool get isUnlocked;

  /// Encrypts [plaintext]; it only opens with the same [context]. Fails
  /// while locked.
  Future<AppResult<SealedBlob>> sealBlob(String plaintext, {required String context});
  Future<AppResult<String>> openBlob(SealedBlob blob, {required String context});

  /// Which key [sealBlob] uses, without revealing it.
  Future<AppResult<String>> keyFingerprint();

  /// Whether a blob sealed with the key [fingerprint] opens here.
  Future<bool> canOpen(String fingerprint);

  /// Whether that key still opens the stored vault: false once the passphrase
  /// was changed on another device.
  Future<AppResult<bool>> keyIsCurrent();
}

abstract interface class VaultRepo implements SyncSealer {
  @override
  Stream<bool> watchUnlocked();
  @override
  bool get isUnlocked;

  /// Whether a vault has been set up (on this Google account).
  Future<AppResult<bool>> exists();

  /// Sets up a new vault. Returns the recovery key the user must save.
  Future<AppResult<String>> create(String passphrase);
  Future<AppResult<void>> unlock(String passphrase);
  Future<AppResult<void>> unlockWithRecoveryKey(String recoveryKey);

  /// The recovery key of the unlocked vault.
  Future<AppResult<String>> recoveryKey();

  /// Re-encrypts every row under [next]. Returns the new recovery key.
  Future<AppResult<String>> changePassphrase(String next);
  Future<AppResult<VaultEntry>> update(String entryId, NewSecret secret);
  Future<AppResult<List<VaultEntry>>> list(String projectId, {VaultEnv? env});
  Future<AppResult<VaultEntry>> add(String projectId, NewSecret secret);
  Future<AppResult<String>> reveal(String entryId);
  Future<AppResult<void>> delete(String entryId);
  void lock();

  /// Encrypts [plaintext] with the vault key; it only opens with the same
  /// [context]. Fails while locked.
  @override
  Future<AppResult<SealedBlob>> sealBlob(String plaintext, {required String context});
  @override
  Future<AppResult<String>> openBlob(SealedBlob blob, {required String context});

  /// Which key the unlocked vault holds, without revealing it.
  @override
  Future<AppResult<String>> keyFingerprint();

  @override
  Future<AppResult<bool>> keyIsCurrent();
}

abstract interface class ServerRepo {
  Stream<List<ServerProfile>> watchServers();
  Future<AppResult<ServerProfile>> save(ServerProfile profile);

  /// Removes the profile only; the caller deletes its vault entry.
  Future<AppResult<void>> delete(String id);
  Future<List<LocalSshKey>> listLocalKeys();

  /// The private key at [path] as unencrypted PEM ([passphrase] opens an
  /// encrypted one). Only ever handed straight to the vault.
  Future<AppResult<String>> readPrivateKey(String path, {String? passphrase});

  /// A pasted or picked private key [pem] as unencrypted PEM, checked and
  /// opened with [passphrase] when it has one.
  Future<AppResult<String>> openPrivateKey(String pem, {String? passphrase});
}

abstract interface class SshConnector {
  Future<AppResult<TerminalSession>> open(ServerProfile server);

  /// The server's host key, without logging in.
  Future<AppResult<HostKey>> probe(String host, int port);

  /// Test connection: logs in to [server] with [secret] (PEM key or
  /// password) and returns the host key it presented. A pinned key on
  /// [server] must match; an unpinned one is accepted (that's how it gets
  /// pinned).
  Future<AppResult<HostKey>> test(ServerProfile server, String secret);

  /// Runs [command] on [server] without a PTY (like `ssh host 'command'`)
  /// and returns its output once it exits. Same vault key and pinned host
  /// key as [open]. Fails (instead of returning) on a connection problem or
  /// after [timeout]; a non-zero exit is an [Ok] with that exit code.
  /// [stdin] is sent to the command, then end-of-file (uploads, and secrets
  /// that must not show up in a command line).
  Future<AppResult<SshExecResult>> exec(
    ServerProfile server,
    String command, {
    Duration timeout = const Duration(seconds: 20),
    List<int>? stdin,
  });
}

/// Agentless monitoring and maintenance of linked servers, over the same SSH
/// login as [SshConnector] (vault key, pinned host key). Only the fixed
/// commands of core `servers/server_ops.dart` are ever sent.
abstract interface class ServerOps {
  /// Runs the read-only probe ([kServerProbeScript]) and parses it. The
  /// CPU share needs two samples: the caller fills it in
  /// ([cpuPercentBetween]). Fails when the server can't be reached.
  Future<AppResult<ServerStats>> sample(ServerProfile server);

  /// Runs [action]'s allow-listed command ([maintenanceCommand]). A non-zero
  /// exit is an [Ok] with that exit code; fails on a connection problem.
  Future<AppResult<MaintenanceResult>> run(ServerProfile server, MaintenanceAction action);
}

abstract interface class SystemMonitor {
  Stream<ResourceSnapshot> watch(Duration every);
}

/// Per-core load, frequency, temperature, processes and mounted disks.
/// Costlier than [SystemMonitor]: only watched while the System page is open.
abstract interface class SystemDetailsSource {
  Stream<SystemDetails> watch(Duration every);
}

/// Folder sizes under a root. Cancelling the subscription stops the scan.
abstract interface class DiskScanner {
  Stream<DiskScanProgress> scan(String root);
}

/// Frees disk space. [estimate] and [clean] share one code path, so what the
/// preview shows is what gets removed.
abstract interface class DiskCleaner {
  /// What each category of [cleanupCatalog] would free now. Categories this
  /// machine has nothing for are left out.
  Future<List<CleanupEstimate>> estimate({required CleanupOptions options});

  /// Cleans [selected] (estimates from [estimate]), reporting each category.
  Future<CleanupResult> clean(
    List<CleanupEstimate> selected, {
    required CleanupOptions options,
    void Function(CleanupProgress progress)? onProgress,
  });

  /// Files of at least [minBytes] under [root] not opened for [olderThan].
  Future<List<LargeFile>> findLargeFiles({
    required String root,
    required int minBytes,
    required Duration olderThan,
  });

  /// Moves [paths] to the Trash; the bytes moved.
  Future<AppResult<int>> trash(List<String> paths);
}

/// Settings a cleanup run needs.
class CleanupOptions {
  const CleanupOptions({this.workspaceRoots = const [], this.staleBuildDays = 30, this.journalCapMb = 200});
  final List<String> workspaceRoots;
  final int staleBuildDays;
  final int journalCapMb;
}

/// The root helper shipped with the `.deb` (`/usr/lib/workpulse/wp-system-helper`),
/// run through `pkexec`. It only knows a fixed list of subcommands.
abstract interface class PrivilegedHelper {
  /// The subcommands this machine supports (no password needed); empty when
  /// the helper isn't installed.
  Future<Set<String>> supported();

  /// Runs [steps] (subcommand + arguments each) after one password prompt.
  Future<AppResult<String>> run(List<List<String>> steps);

  /// Whether the CPU power counter can be read without root.
  Future<bool> raplReadable();
}

/// Notifications: desktop (libnotify) plus the in-app bell.
abstract interface class NotificationCenter {
  Stream<List<AppNotification>> watch();
  Future<void> post(AppNotification notification);
  Future<void> markRead(String id);
  Future<void> markAllRead();

  /// Deletes every notification.
  Future<void> clearAll();
}

/// Finds newer releases and installs them from their `.deb`.
abstract interface class Updater {
  String get currentVersion;
  InstallKind get installKind;
  Future<Release?> latest({bool prerelease = false});

  /// Downloads the release's `.deb`. Progress 0..1; completes once the file
  /// matches `SHA256SUMS`, and errors (with an [AppFailure]) otherwise.
  Stream<double> download(Release release);

  /// Installs the downloaded package with apt, asking for the administrator
  /// password through the system prompt. Fails with an [AppFailure] when the
  /// prompt is cancelled or apt fails.
  Future<void> install(Release release);

  /// Quits and starts the newly installed version.
  Future<void> restart();
}

abstract interface class NotesRepo {
  Stream<List<Note>> watchNotes();
  Future<Note> upsertNote(Note note);
  Future<void> deleteNote(String id);
  Stream<List<Sticky>> watchStickies();
  Future<Sticky> upsertSticky(Sticky sticky);
  Future<void> deleteSticky(String id);

  /// Rewrites positions so [orderedIds] appear in that order.
  Future<void> reorderStickies(List<String> orderedIds);

  Stream<List<Todo>> watchTodos();

  /// Adds or replaces a todo. Its title is trimmed and must not be empty.
  Future<Todo> upsertTodo(Todo todo);
  Future<void> deleteTodo(String id);
}

/// GitHub Actions (later maybe other CI) for one pipeline project: runs,
/// jobs and deployments, read by polling. [projectId] is the
/// `PipelineProject.projectId`.
abstract interface class CiProvider {
  /// Recent workflow runs, newest first.
  Stream<List<WorkflowRun>> watchRuns(String projectId);

  /// Recent deployments, newest first, each with its latest status.
  Stream<List<Deployment>> watchDeployments(String projectId);

  /// Fetches runs and deployments now (Sync now).
  Future<AppResult<void>> refresh(String projectId);

  /// The jobs of one run (with steps and the runner that took each).
  Future<AppResult<List<WorkflowJob>>> jobs(String projectId, int runId);

  /// What GitHub attached to a job: why it didn't start (billing, no
  /// runner), `::error::` lines, warnings.
  Future<AppResult<List<JobAnnotation>>> jobAnnotations(String projectId, int jobId);

  /// A job's raw log; Ok(null) while GitHub has none for it yet (a job that
  /// is still queued or never started).
  Future<AppResult<String?>> jobLog(String projectId, int jobId);

  /// The repo's default branch (what the Deploy dialog starts with).
  Future<AppResult<String>> defaultBranch(String projectId);

  /// The commit [ref] (branch, tag or SHA) points at, with its CI state.
  Future<AppResult<RefHead>> refHead(String projectId, String ref);

  /// Starts the repo's deploy workflow (`workflow_dispatch`) for [environment] at [ref].
  ///
  /// [runOn] [DeployTarget.hosted] runs it on a GitHub-hosted runner for this
  /// dispatch only (the repo's `RUNS_ON_DEPLOY` is switched and put back once
  /// GitHub has placed the job). [DeployTarget.laptop] isn't a CI dispatch
  /// and fails. [sha]: the full commit [ref] was checked at; a workflow with
  /// a `ref` input gets it instead of [ref], so a job that starts later still
  /// deploys the checked commit. Prod is refused without it.
  Future<AppResult<void>> dispatchDeploy(
    String projectId,
    VaultEnv environment, {
    required String ref,
    String? sha,
    DeployTarget runOn = DeployTarget.pool,
  });

  /// Runs [runId] again; with [failedOnly], only its failed jobs. This and
  /// [rerunOnHosted] refuse a run that deploys prod ([kNoProdRerun]).
  Future<AppResult<void>> rerun(String projectId, int runId, {bool failedOnly = false});

  /// Moves a run stuck in the queue to GitHub-hosted runners: cancels it
  /// (when still active) and runs it again with its runner variable
  /// (`RUNS_ON_DEPLOY` for `deploy.yml`, else `RUNS_ON`) switched to
  /// GitHub-hosted for that re-run only.
  Future<AppResult<void>> rerunOnHosted(String projectId, int runId);
  Future<AppResult<void>> cancel(String projectId, int runId);
}

/// The machines running `wp-agent`, with the `status.json` each last wrote.
abstract interface class RunnerHostRepo {
  Stream<List<RunnerHost>> watchHosts();

  /// Reads every host's `status.json` now.
  Future<AppResult<void>> refresh();

  /// What the server behind [serverId] (a `ServerProfile.id`) offers:
  /// `wp-agent --probe` when the agent is installed, else the kernel's view
  /// (`nproc`, `/proc/meminfo`, `df`). Read-only.
  Future<AppResult<RunnerHostProbe>> probe(String serverId);

  /// Adds the server behind [serverId] as a runner host named [name]
  /// (one host per server profile). [probe] is what [probe] found.
  Future<AppResult<RunnerHost>> add({
    required String serverId,
    required String name,
    RunnerHostProbe? probe,
    List<String> labels = const ['wp-ci', 'wp-deploy'],
  });

  /// Forgets the host (and its project pins). With [stopAgent], first stops
  /// the stack on the host (`docker compose down`: the agent deregisters its
  /// runners) and deletes the runner PAT file and WorkPulse's stack
  /// directory there; without it nothing changes on the host.
  Future<AppResult<void>> remove(String hostId, {bool stopAgent = false});

  /// Installs wp-agent on the host, or reinstalls it: uploads the stack
  /// (`infra/runners` and the agent's sources, shipped with the app), pushes
  /// the config and starts `make up` there (the images build on the host).
  /// A `workpulse-runners` stack set up by hand is adopted (same compose
  /// project), not duplicated. [runnerPat] is stored in the vault (the host
  /// keeps only its id) and written to the host's `github.token`; null keeps
  /// the PAT already there. Returns a summary for the user.
  Future<AppResult<String>> install(String hostId, {String? runnerPat});

  /// [install] without a new PAT: the agent version shipped with the app.
  Future<AppResult<String>> update(String hostId);

  /// Writes the host's `config.json` (the repos of the projects that run
  /// on it) with a new `configVersion`, which it returns; the agent applies
  /// it without a restart. Refuses public repos and repos whose visibility
  /// is unknown.
  Future<AppResult<int>> pushConfig(String hostId);

  /// Rotates the runner PAT: into the vault and the host's `github.token`
  /// (the agent rereads it). Never stored in the database or logged.
  Future<AppResult<void>> setRunnerPat(String hostId, String pat);

  /// Drain: the agent registers no new runners and removes idle ones;
  /// running jobs finish. False lifts it.
  Future<AppResult<void>> setDraining(String hostId, bool draining);

  /// Disable: drained on the host, and WorkPulse stops reading it until it
  /// is enabled again (which lifts the drain unless Drain was on).
  Future<AppResult<void>> setEnabled(String hostId, bool enabled);

  /// Saves the host's settings (Settings → Pipelines, #60): [settings],
  /// the runner classes it serves, enabled and drain; then writes its
  /// config.json like [pushConfig]. Ok(version) once written; Ok(null) when
  /// the host can't be reached: the push is pending and happens the next
  /// time WorkPulse reaches the host. Nothing is stored when the config
  /// would be refused (public repo, runner name too long).
  Future<AppResult<int?>> saveSettings(
    String hostId, {
    required HostSettings settings,
    required List<String> labels,
    required bool enabled,
    required bool draining,
  });

  /// [pushConfig] after a project or queue change, with the same pending
  /// rule as [saveSettings]: Ok(null) when the host can't be reached.
  Future<AppResult<int?>> applyConfig(String hostId);
}

/// The queue policy every runner host shares (Settings → Pipelines → Queue
/// policy, `Settings` key `pipelines.queue`).
abstract interface class PipelineQueueStore {
  /// Null until the user saved one (hosts keep their own until then).
  Stream<PipelineQueueSettings?> watch();
  Future<AppResult<void>> save(PipelineQueueSettings settings);
}

/// Each project's pipeline settings (where its jobs run).
abstract interface class PipelineProjectStore {
  Stream<List<PipelineProject>> watch();

  /// Adds or replaces the settings of [project]'s `projectId`.
  Future<AppResult<PipelineProject>> save(PipelineProject project);
  Future<AppResult<void>> delete(String projectId);
}

/// Which vault entry feeds each variable of a project's local deploy, per
/// environment. Stores entry ids only, never secret values.
abstract interface class DeploySecretBindingStore {
  /// [projectId]'s bindings (every environment), by variable name, then
  /// environment name.
  Stream<List<DeploySecretBinding>> watch(String projectId);

  /// Adds or replaces the binding for its project, environment and variable.
  /// Fails for `dev` or a name that isn't a valid variable name.
  Future<AppResult<void>> bind(DeploySecretBinding binding);
  Future<AppResult<void>> unbind(String projectId, VaultEnv environment, String envVar);
}

/// Reads a project's `.workpulse/deploy.yml` from its local clone
/// ([Project.localPath]).
abstract interface class DeployRecipeSource {
  /// Ok(null) when no recipe is found (on GitHub's default branch, or in
  /// the local clone); an [UnknownFailure] naming the file and the problem
  /// when the recipe can't be read or parsed. [DeployRecipe.origin] says
  /// where it was read.
  Future<AppResult<DeployRecipe?>> load(Project project);
}

/// A deploy started by [LocalDeployer].
abstract interface class LocalDeployRun {
  LocalDeployPlan get plan;

  /// The GitHub deployment it is recorded as; null until it is (while the
  /// recipe's checks run, or when they failed).
  int? get deploymentId;

  /// Output lines (stdout and stderr, without line ends), with every
  /// injected secret value masked.
  Stream<String> get output;

  /// The command's exit code; non-zero when it failed or was cancelled.
  /// Completes once GitHub has the final status and the worktree is gone.
  Future<int> get exitCode;

  /// Stops the command (hangs up its terminal, then kills it).
  Future<void> cancel();
}

/// Runs a repo's `.workpulse/deploy.yml` recipe without GitHub Actions, on
/// this machine or on a runner host over SSH, and records it as a GitHub
/// Deployment (`payload.source: workpulse-local` / `workpulse-host`).
abstract interface class LocalDeployer {
  /// Checks a deploy of [project] to [environment] at [ref] could start:
  /// the local clone exists, [ref] resolves to a commit, the recipe at that
  /// commit allows [environment]. Missing bindings and a locked vault come
  /// back in the plan ([LocalDeployPlan.blocker]) so they can be listed.
  Future<AppResult<LocalDeployPlan>> plan(
    PipelineProject project,
    VaultEnv environment, {
    required String ref,
  });

  /// Checks out [plan]'s commit (a temporary worktree here, or a tar of it
  /// unpacked in a throwaway container on [host]), runs the recipe's
  /// `checks` first when [runChecks] (stopping at the first failure, which
  /// sets the `workpulse/checks` commit status to failure and creates no
  /// deployment), then creates the GitHub deployment (status
  /// `in_progress`) and runs the recipe's command with the bound vault
  /// secrets plus `DEPLOY_ENV` and `DEPLOY_REF` in its environment
  /// (docs/pipelines/deploy-contract.md). The exit code sets the final
  /// status; the checkout is removed in every case.
  ///
  /// Fails without starting when the plan is blocked, a secret can't be
  /// read, a deploy of the project is already running, [host] can't run it
  /// (no server, a public repo), or [runChecks] is asked for on prod while
  /// the recipe at that commit has no checks ([noProdChecksReason]).
  Future<AppResult<LocalDeployRun>> run(LocalDeployPlan plan, {bool runChecks = true, RunnerHost? host});

  /// Startup: deploys the last session left running are marked failed
  /// (locally and, best effort, on GitHub) and their worktrees removed.
  Future<void> recover();
}

/// The Release board's data: what each linked repo has deployed and
/// published, read from GitHub (no Actions minutes used).
abstract interface class ReleaseBoardSource {
  /// The default branch's checks, the deployments, the newest release and
  /// tags, the recipe on the default branch and its publish targets' status.
  Future<AppResult<RepoBoardSnapshot>> load(Project project);

  /// Actions minutes [account] used this month against [included]; needs
  /// the sign-in to read the account's billing usage.
  Future<AppResult<ActionsMinutes>> actionsMinutes({required String account, required int included});
}

/// Reads the newest published version of each publish target (registries,
/// stores). Never fails as a whole: a target that can't be read gets a
/// [PublishState.error] or [PublishState.needsCredential] status.
abstract interface class PublishStatusSource {
  Future<List<PublishStatus>> statuses(Project project, List<PublishTarget> targets, {ReleaseInfo? release});
}

/// Prepare repo: proposes a recipe for a repo and opens a pull request with
/// it (never pushes to the default branch).
abstract interface class RepoPreparer {
  Future<AppResult<RepoProposal>> propose(Project project);

  /// Opens a PR adding `.workpulse/deploy.yml` and, when the sign-in may
  /// change workflows, `.github/workflows/deploy.yml` (else its text goes in
  /// the PR description). Returns the PR's URL.
  Future<AppResult<Uri>> openPullRequest(Project project, RepoProposal proposal);
}

abstract interface class AgentRuntime {
  /// Where `claude` is, its version and whether it is signed in; NotFound when missing.
  Future<AppResult<CliInfo>> detect();

  /// Runs one step. The stream ends after a [RunResult] or a [RunError].
  Stream<RunEvent> run(AgentInvocation invocation);

  /// Stops the run started for [runId], if any.
  Future<void> cancel(String runId);
}

/// The optional small local model (Ollama) for triage, summaries and lessons.
abstract interface class LocalModel {
  Future<bool> available();

  /// One JSON answer to [prompt]; Err when the model is off or the reply is not JSON.
  Future<AppResult<Map<String, Object?>>> json(LocalPrompt prompt);
}

/// What agents learned from mistakes.
abstract interface class LessonStore {
  /// Lessons for [query], ranked and within the prompt limits.
  Future<List<Lesson>> relevant(LessonQuery query, {int limit = 5, int maxTokens = 300});

  /// Adds [lesson], or counts a hit when the same rule exists.
  Future<AppResult<Lesson>> upsert(Lesson lesson);

  Future<AppResult<void>> setStatus(String id, LessonStatus status);
  Future<AppResult<void>> edit(String id, String rule);

  /// All lessons of [projectId] plus the global ones; every lesson when null.
  Stream<List<Lesson>> watch({String? projectId});
}

/// Agent runs, persisted so they survive a restart.
abstract interface class AgentRunRepo {
  /// Runs that are not done or cancelled; every project's when [projectId] is null.
  Stream<List<AgentRun>> watchActive({String? projectId});
  Future<AgentRun?> byId(String id);
  Future<AppResult<void>> save(AgentRun run);

  /// Weighted tokens [projectId] used on [day] (local date).
  Future<int> usedOn(String projectId, DateTime day);

  /// Records one line of what a run streamed (the run drawer's live output).
  Future<void> log(String runId, RunLogKind kind, String body);

  /// What [runId] streamed, oldest first (the newest few hundred lines).
  Stream<List<RunLogLine>> watchLog(String runId);
}

/// A git worktree per task, and the repo's checks run in it.
abstract interface class AgentWorkspace {
  Future<AppResult<Worktree>> open(RepoRef repo, String branch);
  Future<AppResult<CheckReport>> runChecks(Worktree worktree);
  Future<AppResult<void>> remove(Worktree worktree);

  /// The branch's changes since it left the default branch (`git diff`),
  /// at most [maxChars] long: what the review reads instead of transcripts.
  Future<AppResult<String>> diff(Worktree worktree, {int maxChars = 6000});
}

/// The app's side of publishing agent work: it pushes `agent/*` branches and
/// opens the PR; agents never push. Merging happens only after the user
/// approved the merge gate.
abstract interface class AgentPublisher {
  /// Pushes [worktree]'s branch and opens a PR whose body closes the issue.
  /// Returns the PR number.
  Future<AppResult<int>> openPr(Worktree worktree, {required String title, required String body});

  Future<AppResult<void>> merge(RepoRef repo, int prNumber);
}

/// The run loop: picks issues, runs steps, and carries out the engine's
/// effects. Screens hand it the transitions they cause (gate approvals …).
abstract interface class AgentLoop {
  /// Carries out [transition]'s effects and writes its chat lines; [before]
  /// is the run as it was. The run itself is already saved.
  Future<void> handle(AgentRun before, Transition transition);

  /// Something changed (a gate was approved, a setting flipped): look for work now.
  void poke();
}

/// Chat threads: requirement chats with the user and agent-to-agent task threads.
abstract interface class AgentChatRepo {
  Stream<List<AgentThread>> watchThreads({String? projectId});
  Stream<List<AgentMessage>> watchMessages(String threadId);
  Future<AppResult<AgentThread>> createThread(AgentThread thread);
  Future<AppResult<void>> post(AgentMessage message);

  /// Remembers what [threadId] led to: its run, and its issue once GitHub
  /// numbered it. A null leaves that value as it is.
  Future<AppResult<void>> link(String threadId, {String? runId, int? issueNumber});
  Future<AppResult<void>> markSeen(String threadId);

  /// Marks [threadId] as waiting on the user (a gate, a question, a block).
  Future<AppResult<void>> flag(String threadId);
}

/// How a fingerprint, face or screen-lock check ended.
enum DeviceAuthResult {
  /// The person confirmed.
  ok,

  /// They cancelled or failed the check.
  cancelled,

  /// No biometrics or screen lock set up, or the device cannot check.
  unavailable,
}

/// The device's own check (fingerprint, face or screen lock) before the
/// vault opens, a prod shell starts, or a merge or budget gate is approved
/// from the phone. Failing closed: anything but [DeviceAuthResult.ok] means no.
abstract interface class DeviceAuth {
  /// Whether this device can check at all.
  Future<bool> available();

  /// Asks, with [reason] on the system sheet.
  Future<DeviceAuthResult> confirm(String reason);
}

/// Installs and runs hosted apps: long-running compose projects that keep
/// going whatever project is active.
abstract interface class HostedAppRepo {
  /// Lines from the running command, for the details panel. Never secrets.
  Stream<String> get output;

  /// Reads [kHostedManifestPath] in [folder].
  Future<AppResult<HostedAppManifest>> manifest(String folder);

  Future<List<HostedCheck>> check(HostedAppManifest manifest, String folder);

  Future<HostedExisting> existing(HostedAppManifest manifest, String folder);

  /// Writes settings and secret files, then starts the app. [secrets] maps a
  /// secret file name to its value. Files that already exist in `generated`,
  /// and settings or secrets not given, are left as they are.
  Future<AppResult<void>> install(
    HostedAppManifest manifest,
    HostedInstall install, {
    Map<String, String> secrets,
  });

  Future<HostedStatus> status(HostedAppManifest manifest, HostedInstall install);
  Future<AppResult<void>> start(HostedAppManifest manifest, HostedInstall install);
  Future<AppResult<void>> stop(HostedAppManifest manifest, HostedInstall install);
  Future<AppResult<void>> restart(HostedAppManifest manifest, HostedInstall install);

  /// Backs up the data, pulls and builds the new version, and puts the old one
  /// back if it does not come up healthy.
  Future<AppResult<void>> update(HostedAppManifest manifest, HostedInstall install);
}

/// Stops this machine from sleeping while it is on mains power. It runs as its
/// own user service, so it holds with WorkPulse closed.
abstract interface class KeepAwake {
  Future<bool> isOn();
  Future<AppResult<void>> set({required bool on});
}
