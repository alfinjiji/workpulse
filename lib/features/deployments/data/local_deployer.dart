import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';
import '../../../core/github/github_client.dart';

/// What GitHub records as the deployment's `payload.source`.
const kLocalDeploySource = 'workpulse-local';

/// Deploys from this machine: checks out the commit in a temporary git
/// worktree of the project's clone, records a GitHub deployment, and runs
/// the recipe's command on a terminal with the bound vault secrets in its
/// environment. Each run is a row in `local_deploy_runs` (no secrets).
class GitLocalDeployer implements LocalDeployer {
  GitLocalDeployer({
    required GitHubClient client,
    required AppDatabase db,
    required VaultRepo vault,
    required DeploySecretBindingStore bindings,
    required TerminalLauncher terminals,
    required Future<Project?> Function(String projectId) project,
    this.onRecorded,
    String? home,
    Directory? tempRoot,
    DateTime Function()? clock,
    this.git = 'git',
    this.fetchTimeout = const Duration(seconds: 60),
  }) : _gh = client,
       _db = db,
       _vault = vault,
       _bindings = bindings,
       _terminals = terminals,
       _project = project,
       _home = home ?? Platform.environment['HOME'] ?? '',
       _tempRoot = tempRoot ?? Directory.systemTemp,
       _clock = clock ?? DateTime.now;

  final GitHubClient _gh;
  final AppDatabase _db;
  final VaultRepo _vault;
  final DeploySecretBindingStore _bindings;
  final TerminalLauncher _terminals;
  final Future<Project?> Function(String projectId) _project;
  final String _home;
  final Directory _tempRoot;
  final DateTime Function() _clock;
  final String git;
  final Duration fetchTimeout;

  /// Called with the project id when one of its deployments changed on
  /// GitHub (created, finished), so the Deployments tab can refresh.
  final void Function(String projectId)? onRecorded;

  static final _log = Logger('local-deploy');
  static final _random = Random();

  /// Project id → the id of its running deploy (or `''` while starting).
  final _active = <String, String>{};

  String _expand(String path) => path == '~' || path.startsWith('~/') ? _home + path.substring(1) : path;

  // --- plan ---------------------------------------------------------------------

  @override
  Future<AppResult<LocalDeployPlan>> plan(
    PipelineProject project,
    VaultEnv environment, {
    required String ref,
  }) async {
    final name = ref.trim();
    if (name.isEmpty) return const Err(UnknownFailure('Type a branch, tag or commit SHA'));
    if (name.startsWith('-') || name.contains(RegExp(r'[\s\x00-\x1f~^:?*\[\\]'))) {
      return Err(UnknownFailure('"$name" is not a branch, tag or commit SHA'));
    }
    final local = (await _project(project.projectId))?.localPath;
    if (local == null || local.trim().isEmpty) {
      return const Err(
        UnknownFailure('This project has no local folder: set it in Settings → Accounts & projects'),
      );
    }
    final dir = _expand(local);
    if (!Directory(dir).existsSync()) return Err(NotFoundFailure("The local clone $local doesn't exist"));
    if (!(await _git(['rev-parse', '--git-dir'], dir)).ok) {
      return Err(UnknownFailure('$local is not a git clone'));
    }
    final sha = await _resolve(dir, name);
    if (sha == null) return Err(NotFoundFailure("Couldn't find $name on origin or in $local"));
    final short = sha.substring(0, min(7, sha.length));
    final text = await _git(['show', '$sha:$kDeployRecipePath'], dir);
    if (!text.ok) return Err(NotFoundFailure('No $kDeployRecipePath at $name ($short)'));
    try {
      return Ok(
        LocalDeployPlan.of(
          projectId: project.projectId,
          repo: project.repo,
          localPath: local,
          environment: environment,
          ref: name,
          sha: sha,
          recipe: parseDeployRecipe(text.out, file: '$kDeployRecipePath at $name'),
          bindings: await _bindings.watch(project.projectId).first,
          vaultUnlocked: _vault.isUnlocked,
        ),
      );
    } on FormatException catch (e) {
      return Err(UnknownFailure(e.message));
    }
  }

  /// The commit [ref] is on origin (fetched now), else locally.
  Future<String?> _resolve(String dir, String ref) async {
    if ((await _git(['fetch', '--no-tags', '--quiet', 'origin', ref], dir, timeout: fetchTimeout)).ok) {
      final r = await _git(['rev-parse', '--verify', '--quiet', 'FETCH_HEAD^{commit}'], dir);
      if (r.ok) return r.out.trim();
    }
    for (final c in ['refs/remotes/origin/$ref', ref]) {
      final r = await _git(['rev-parse', '--verify', '--quiet', '$c^{commit}'], dir);
      if (r.ok) return r.out.trim();
    }
    return null;
  }

  // --- run ----------------------------------------------------------------------

  @override
  Future<AppResult<LocalDeployRun>> run(LocalDeployPlan plan) async {
    if (plan.blocker case final b?) return Err(VaultFailure(b));
    if (_active.containsKey(plan.projectId)) {
      return const Err(ConflictFailure('A deploy of this project from this machine is already running'));
    }
    _active[plan.projectId] = '';
    try {
      final r = await _start(plan);
      if (r.isErr) _active.remove(plan.projectId);
      return r;
    } on Object catch (e, st) {
      _active.remove(plan.projectId);
      _log.warning('Local deploy failed to start', e, st);
      return Err(UnknownFailure("Couldn't start the deploy: $e"));
    }
  }

  Future<AppResult<LocalDeployRun>> _start(LocalDeployPlan plan) async {
    // Every secret is read before anything is created.
    if (plan.needsVault && !_vault.isUnlocked) {
      return const Err(VaultFailure('Unlock the vault to deploy from this machine'));
    }
    final secrets = <String, String>{};
    for (final MapEntry(key: name, value: entryId) in plan.bindings.entries) {
      switch (await _vault.reveal(entryId)) {
        case Ok(:final value):
          secrets[name] = value;
        case Err(:final error):
          return Err(VaultFailure("Couldn't read the vault entry bound to $name: ${error.message}"));
      }
    }

    final id =
        '${_clock().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(1 << 32).toRadixString(36)}';
    final clone = _expand(plan.localPath);
    final worktree = p.join(_tempRoot.path, 'workpulse-deploy-$id');
    _active[plan.projectId] = id;
    await _db
        .into(_db.localDeployRuns)
        .insert(
          LocalDeployRunsCompanion.insert(
            id: id,
            projectId: plan.projectId,
            repo: plan.repo.fullName,
            environment: plan.environment.name,
            ref: plan.ref,
            sha: plan.sha,
            status: LocalDeployStatus.running.name,
            worktreePath: Value(worktree),
            startedAt: _clock(),
          ),
        );

    int? deploymentId;
    Future<AppResult<LocalDeployRun>> fail(AppFailure f, {String? githubDescription}) async {
      if (deploymentId case final d? when githubDescription != null) {
        await _setStatus(plan.repo, d, 'failure', githubDescription);
      }
      await _removeWorktree(clone, worktree);
      await _finishRow(id, LocalDeployStatus.failed, null);
      return Err(f);
    }

    final add = await _git(['worktree', 'add', '--detach', worktree, plan.sha], clone);
    if (!add.ok) return fail(UnknownFailure("Couldn't check out ${plan.ref}: ${add.err.trim()}"));

    // The recipe as of the commit, not the working copy.
    DeployRecipe recipe;
    try {
      final file = File(p.join(worktree, kDeployRecipePath));
      recipe = parseDeployRecipe(await file.readAsString(), file: '$kDeployRecipePath at ${plan.ref}');
    } on Object catch (e) {
      return fail(UnknownFailure(e is FormatException ? e.message : "Couldn't read $kDeployRecipePath: $e"));
    }
    if (!recipe.allows(plan.environment)) {
      return fail(UnknownFailure("$kDeployRecipePath at ${plan.ref} doesn't allow ${plan.environment.name}"));
    }
    if (recipe.env.any((n) => !secrets.containsKey(n))) {
      return fail(const VaultFailure('The recipe changed: check its deploy secrets again'));
    }

    final created = await _gh.post('/repos/${plan.repo.fullName}/deployments', {
      'ref': plan.ref,
      'environment': plan.environment.name,
      'description': 'Deploy from ${Platform.localHostname} with WorkPulse',
      'auto_merge': false,
      'required_contexts': <String>[],
      'production_environment': plan.environment == VaultEnv.prod,
      'payload': {'source': kLocalDeploySource, 'sha': plan.sha, 'host': Platform.localHostname},
    });
    switch (created) {
      case Ok(value: final Map<String, Object?> d) when d['id'] is int:
        deploymentId = d['id']! as int;
        if (d['sha'] case final String s when s != plan.sha) {
          return fail(
            ConflictFailure('${plan.ref} moved on GitHub while preparing the deploy; try again'),
            githubDescription: '${plan.ref} moved before the deploy started',
          );
        }
      case Ok():
        return fail(const UnknownFailure("GitHub didn't create the deployment"));
      case Err(:final error):
        return fail(UnknownFailure("Couldn't record the deployment on GitHub: ${error.message}"));
    }
    final depId = deploymentId;
    await (_db.update(
      _db.localDeployRuns,
    )..where((r) => r.id.equals(id))).write(LocalDeployRunsCompanion(githubDeploymentId: Value(depId)));
    await _setStatus(plan.repo, depId, 'in_progress', 'Running on ${Platform.localHostname}');
    onRecorded?.call(plan.projectId);

    final session = await _terminals.command(
      'bash',
      ['-c', recipe.command],
      workingDirectory: worktree,
      environment: {
        ...secrets,
        'DEPLOY_ENV': plan.environment.name,
        'DEPLOY_REF': plan.ref,
        'TERM': 'xterm-256color',
      },
    );
    switch (session) {
      case Err(:final error):
        return fail(error, githubDescription: "Couldn't start the deploy command");
      case Ok(:final value):
        final run = _LocalRun(plan, depId, secrets.values.toList(), recipe.command);
        unawaited(_follow(run, value, id, clone, worktree));
        return Ok(run);
    }
  }

  /// Streams [session]'s output into [run] and records how it ended.
  Future<void> _follow(
    _LocalRun run,
    TerminalSession session,
    String id,
    String clone,
    String worktree,
  ) async {
    final plan = run.plan;
    run._session = session;
    final done = run._pipe(session.output);
    var code = -1;
    try {
      code = await session.exitCode;
      // Let the last output arrive (the PTY closes it after the exit).
      await done.timeout(const Duration(seconds: 2), onTimeout: () {});
    } on Object catch (e) {
      _log.warning('Local deploy ${plan.projectId}: $e');
    }
    final status = run._cancelled
        ? LocalDeployStatus.cancelled
        : code == 0
        ? LocalDeployStatus.success
        : LocalDeployStatus.failed;
    run._line(switch (status) {
      LocalDeployStatus.success => 'Deploy succeeded.',
      LocalDeployStatus.cancelled => 'Deploy cancelled.',
      _ => 'Deploy failed (exit code $code).',
    });
    try {
      await _setStatus(
        plan.repo,
        run.deploymentId,
        status == LocalDeployStatus.success ? 'success' : 'failure',
        switch (status) {
          LocalDeployStatus.success => 'Deployed from ${Platform.localHostname}',
          LocalDeployStatus.cancelled => 'Cancelled on ${Platform.localHostname}',
          _ => 'Failed on ${Platform.localHostname} (exit code $code)',
        },
      );
      await _removeWorktree(clone, worktree);
      await _finishRow(id, status, code);
      await _prune(plan.projectId);
    } on Object catch (e, st) {
      _log.warning('Local deploy ${plan.projectId}: finishing failed', e, st);
    } finally {
      if (_active[plan.projectId] == id) _active.remove(plan.projectId);
      onRecorded?.call(plan.projectId);
      run._end(code == 0 && run._cancelled ? 130 : code);
    }
  }

  // --- recovery -----------------------------------------------------------------

  @override
  Future<void> recover() async {
    final ours = _active.values.toSet();
    final stale = await (_db.select(
      _db.localDeployRuns,
    )..where((r) => r.status.equals(LocalDeployStatus.running.name))).get();
    final projects = <String>{};
    for (final row in stale.where((r) => !ours.contains(r.id))) {
      projects.add(row.projectId);
      await _finishRow(row.id, LocalDeployStatus.failed, null);
      final repo = RepoRef.parse(row.repo);
      if (row.githubDeploymentId case final d? when repo != null) {
        await _setStatus(repo, d, 'failure', 'WorkPulse stopped during the deploy');
        onRecorded?.call(row.projectId);
      }
      if (row.worktreePath case final wt?) {
        final local = (await _project(row.projectId))?.localPath;
        await _removeWorktree(local == null ? null : _expand(local), wt);
      }
    }
    for (final id in projects) {
      await _prune(id);
    }
  }

  // --- helpers ------------------------------------------------------------------

  /// Best effort: a failed status update is logged, not fatal.
  Future<void> _setStatus(RepoRef repo, int deploymentId, String state, String description) async {
    final r = await _gh.post('/repos/${repo.fullName}/deployments/$deploymentId/statuses', {
      'state': state,
      'description': description.length > 140 ? description.substring(0, 140) : description,
    });
    if (r case Err(:final error)) {
      _log.warning('Deployment $deploymentId status $state: ${error.message}');
    }
  }

  Future<void> _finishRow(String id, LocalDeployStatus status, int? exitCode) =>
      (_db.update(_db.localDeployRuns)..where((r) => r.id.equals(id))).write(
        LocalDeployRunsCompanion(
          status: Value(status.name),
          exitCode: Value(exitCode),
          finishedAt: Value(_clock()),
        ),
      );

  /// Keeps the newest [kKeepLocalDeployRuns] rows of [projectId].
  Future<void> _prune(String projectId) async {
    final keep = _db.selectOnly(_db.localDeployRuns)
      ..addColumns([_db.localDeployRuns.id])
      ..where(_db.localDeployRuns.projectId.equals(projectId))
      ..orderBy([OrderingTerm.desc(_db.localDeployRuns.startedAt)])
      ..limit(kKeepLocalDeployRuns);
    await (_db.delete(_db.localDeployRuns)..where(
          (r) =>
              r.projectId.equals(projectId) &
              r.status.equals(LocalDeployStatus.running.name).not() &
              r.id.isNotInQuery(keep),
        ))
        .go();
  }

  Future<void> _removeWorktree(String? clone, String worktree) async {
    if (clone != null && Directory(clone).existsSync()) {
      await _git(['worktree', 'remove', '--force', worktree], clone);
    }
    try {
      final dir = Directory(worktree);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on FileSystemException catch (e) {
      _log.warning("Couldn't remove $worktree: ${e.message}");
    }
    if (clone != null && Directory(clone).existsSync()) await _git(['worktree', 'prune'], clone);
  }

  Future<({bool ok, String out, String err})> _git(
    List<String> args,
    String dir, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      final proc = await Process.start(
        git,
        args,
        workingDirectory: dir,
        environment: const {'GIT_TERMINAL_PROMPT': '0', 'LC_ALL': 'C'},
      );
      final out = proc.stdout.transform(utf8.decoder).join();
      final err = proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode.timeout(
        timeout,
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return (ok: code == 0, out: await out, err: await err);
    } on ProcessException catch (e) {
      return (ok: false, out: '', err: e.message);
    }
  }
}

/// A running deploy: the terminal's output as masked lines.
class _LocalRun implements LocalDeployRun {
  _LocalRun(this.plan, this.deploymentId, List<String> secrets, String command)
    : _masker = SecretLineMasker(secrets) {
    _line(
      'Deploying ${plan.repo.fullName} ${plan.ref} (${plan.shortSha}) to ${plan.environment.name} from this machine',
    );
    _line('Recorded as GitHub deployment $deploymentId');
    _line('\$ $command');
  }

  @override
  final LocalDeployPlan plan;

  @override
  final int deploymentId;

  final SecretLineMasker _masker;
  final _output = StreamController<String>();
  final _exit = Completer<int>();
  TerminalSession? _session;
  var _cancelled = false;

  @override
  Stream<String> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  void _line(String line) {
    if (!_output.isClosed) _output.add(line);
  }

  /// Completes once [bytes] is done.
  Future<void> _pipe(Stream<List<int>> bytes) {
    final done = Completer<void>();
    const Utf8Decoder(allowMalformed: true)
        .bind(bytes)
        .listen(
          (chunk) => _masker.add(chunk).forEach(_line),
          onError: (_) {},
          onDone: () {
            if (_masker.close() case final rest?) _line(rest);
            done.complete();
          },
          cancelOnError: false,
        );
    return done.future;
  }

  void _end(int code) {
    if (_masker.close() case final rest?) _line(rest);
    if (!_exit.isCompleted) _exit.complete(code);
    unawaited(_output.close());
  }

  @override
  Future<void> cancel() async {
    if (_exit.isCompleted) return;
    _cancelled = true;
    await _session?.close();
  }
}
