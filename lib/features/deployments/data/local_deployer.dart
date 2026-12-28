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
    SshConnector? ssh,
    ServerRepo? servers,
    this.hostDeployTimeout = const Duration(minutes: 45),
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
       _ssh = ssh,
       _servers = servers,
       _home = home ?? Platform.environment['HOME'] ?? '',
       _tempRoot = tempRoot ?? Directory.systemTemp,
       _clock = clock ?? DateTime.now;

  final GitHubClient _gh;
  final AppDatabase _db;
  final VaultRepo _vault;
  final DeploySecretBindingStore _bindings;
  final TerminalLauncher _terminals;
  final Future<Project?> Function(String projectId) _project;
  final SshConnector? _ssh;
  final ServerRepo? _servers;

  /// The longest a deploy on a runner host may take (checks included).
  final Duration hostDeployTimeout;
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

  /// One deploy at a time per project and environment.
  static String _slot(LocalDeployPlan plan) => '${plan.projectId}/${plan.environment.name}';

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
    final String sha;
    switch (await _resolve(dir, name)) {
      case Ok(:final value):
        sha = value;
      case Err(:final error):
        return Err(error);
    }
    final short = sha.substring(0, min(7, sha.length));
    final text = await _git(['show', '$sha:$kDeployRecipePath'], dir);
    if (!text.ok) return Err(NotFoundFailure('No $kDeployRecipePath at $name ($short)'));
    final DeployRecipe recipe;
    try {
      recipe = parseDeployRecipe(text.out, file: '$kDeployRecipePath at $name');
    } on FormatException catch (e) {
      return Err(UnknownFailure(e.message));
    }
    // A command that runs a repo script that isn't there would only fail
    // after the checks; say so now.
    if (recipeCommandFile(recipe.command) case final file?) {
      if (!(await _git(['cat-file', '-e', '$sha:$file'], dir)).ok) {
        return Err(
          NotFoundFailure(
            'The recipe runs ./$file, which is not in the repo at $name ($short): '
            'add it, or change "command" in $kDeployRecipePath',
          ),
        );
      }
    }
    try {
      return Ok(
        LocalDeployPlan.of(
          projectId: project.projectId,
          repo: project.repo,
          localPath: local,
          environment: environment,
          ref: name,
          sha: sha,
          recipe: recipe,
          bindings: await _bindings.watch(project.projectId).first,
          vaultUnlocked: _vault.isUnlocked,
        ),
      );
    } on FormatException catch (e) {
      return Err(UnknownFailure(e.message));
    }
  }

  /// The commit [ref] is on origin, fetched now. The clone's own branches
  /// and working copy never decide what is deployed: a branch or tag that
  /// can't be fetched is refused (the local copy may be behind), and only
  /// an exact commit SHA may come from the clone when origin can't be read.
  Future<AppResult<String>> _resolve(String dir, String ref) async {
    final fetch = await _git(['fetch', '--no-tags', '--quiet', 'origin', ref], dir, timeout: fetchTimeout);
    if (fetch.ok) {
      final r = await _git(['rev-parse', '--verify', '--quiet', 'FETCH_HEAD^{commit}'], dir);
      if (r.ok) return Ok(r.out.trim());
    }
    if (RegExp(r'^[0-9a-fA-F]{7,40}$').hasMatch(ref)) {
      final r = await _git(['rev-parse', '--verify', '--quiet', '$ref^{commit}'], dir);
      if (r.ok) return Ok(r.out.trim());
    }
    final why = fetch.err.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? 'no answer';
    if (why.contains("couldn't find remote ref") || why.contains('not our ref')) {
      return Err(
        NotFoundFailure("$ref isn't on origin: push it first, or pick another branch, tag or commit"),
      );
    }
    return Err(
      UnknownFailure(
        "Couldn't fetch $ref from origin ($why), so its newest commit isn't known. Check the network and "
        "GitHub access, then try again: the local copy isn't deployed, since it may be behind",
      ),
    );
  }

  // --- run ----------------------------------------------------------------------

  @override
  Future<AppResult<LocalDeployRun>> run(
    LocalDeployPlan plan, {
    bool runChecks = true,
    RunnerHost? host,
  }) async {
    if (plan.blocker case final b?) return Err(VaultFailure(b));
    if (runChecks) {
      if (noProdChecksReason(plan.environment, plan.recipe) case final why?) return Err(ConflictFailure(why));
    }
    if (_active.containsKey(_slot(plan))) {
      return Err(ConflictFailure('A ${plan.environment.name} deploy of this project is already running'));
    }
    _active[_slot(plan)] = '';
    try {
      final r = host == null ? await _start(plan, runChecks) : await _startOnHost(plan, host, runChecks);
      if (r.isErr) _active.remove(_slot(plan));
      return r;
    } on Object catch (e, st) {
      _active.remove(_slot(plan));
      _log.warning('Deploy failed to start', e, st);
      return Err(UnknownFailure("Couldn't start the deploy: $e"));
    }
  }

  /// Every bound secret, read before anything is created.
  Future<AppResult<Map<String, String>>> _secrets(LocalDeployPlan plan) async {
    if (plan.needsVault && !_vault.isUnlocked) {
      return const Err(VaultFailure('Unlock the vault to deploy without GitHub Actions'));
    }
    final secrets = <String, String>{};
    List<ServerProfile>? servers;
    for (final MapEntry(key: name, value: source) in plan.bindings.entries) {
      var entryId = source;
      if (DeploySecretBinding.parseServerSource(source) case (:final serverId, :final field)) {
        servers ??= await _servers?.watchServers().first ?? const <ServerProfile>[];
        final server = servers.where((s) => s.id == serverId).firstOrNull;
        switch (resolveServerBinding(name, server, field)) {
          case Err(:final error):
            return Err(error);
          case Ok(value: (value: final v?, vaultEntryId: _)):
            secrets[name] = v;
            continue;
          case Ok(value: (value: _, vaultEntryId: final id)):
            entryId = id ?? '';
        }
      }
      switch (await _vault.reveal(entryId)) {
        case Ok(:final value):
          secrets[name] = value;
        case Err(:final error):
          return Err(VaultFailure("Couldn't read the vault entry bound to $name: ${error.message}"));
      }
    }
    // A host bound to the key entry (and the like) would only fail inside
    // the deploy, with the value masked: say which binding is wrong now.
    for (final MapEntry(key: name, value: v) in secrets.entries) {
      if (checkDeployValue(name, v) case final why?) return Err(UnknownFailure(why));
    }
    return Ok(secrets);
  }

  String _newId() =>
      '${_clock().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(1 << 32).toRadixString(36)}';

  Future<void> _insertRow(String id, LocalDeployPlan plan, String? worktree) => _db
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

  Future<AppResult<LocalDeployRun>> _start(LocalDeployPlan plan, bool runChecks) async {
    final secretsR = await _secrets(plan);
    if (secretsR case Err(:final error)) return Err(error);
    final secrets = secretsR.valueOrNull!;

    final id = _newId();
    final clone = _expand(plan.localPath);
    final worktree = p.join(_tempRoot.path, 'workpulse-deploy-$id');
    _active[_slot(plan)] = id;
    await _insertRow(id, plan, worktree);

    Future<AppResult<LocalDeployRun>> fail(AppFailure f) async {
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

    // Checked again on the recipe that is about to run.
    if (runChecks) {
      if (noProdChecksReason(plan.environment, recipe) case final why?) return fail(ConflictFailure(why));
    }

    final run = _LocalRun(plan, secrets.values.toList(), where: 'this machine');
    final checks = runChecks ? recipe.checks : const <RecipeCheck>[];
    if (checks.isEmpty) {
      // Nothing to check first: start the deploy before returning, so its
      // errors show in the Deploy dialog.
      final started = await _startDeploy(run, recipe, worktree, secrets);
      if (started case Err(:final error)) {
        await _finishRow(id, LocalDeployStatus.failed, null);
        await _removeWorktree(clone, worktree);
        return Err(error);
      }
      unawaited(_follow(run, started.valueOrNull!, id, clone, worktree));
      return Ok(run);
    }
    unawaited(_checkThenDeploy(run, recipe, checks, id, clone, worktree, secrets));
    return Ok(run);
  }

  /// Runs [checks] one by one in [worktree] (no secrets in their
  /// environment), records the result as the `workpulse/checks` status, then
  /// deploys when they all passed.
  Future<void> _checkThenDeploy(
    _LocalRun run,
    DeployRecipe recipe,
    List<RecipeCheck> checks,
    String id,
    String clone,
    String worktree,
    Map<String, String> secrets,
  ) async {
    final plan = run.plan;
    String? failed;
    try {
      await _commitStatus(plan, 'pending', 'Running ${checks.length} check(s) on ${Platform.localHostname}');
      for (final c in checks) {
        if (run._cancelled) break;
        run._line('▸ Check ${c.name}: \$ ${c.run}');
        final session = await _terminals.command(
          'bash',
          ['-c', c.run],
          workingDirectory: worktree,
          environment: {
            'CI': 'true',
            'DEPLOY_ENV': plan.environment.name,
            'DEPLOY_REF': plan.ref,
            'TERM': 'xterm-256color',
          },
        );
        switch (session) {
          case Err(:final error):
            run._line("✗ ${c.name}: couldn't start: ${error.message}");
            failed = c.name;
          case Ok(value: final s):
            run._session = s;
            final done = run._pipe(s.output);
            final code = await s.exitCode;
            await done.timeout(const Duration(seconds: 2), onTimeout: () {});
            run._session = null;
            if (code != 0) {
              run._line('✗ ${c.name} failed (exit code $code)');
              failed = c.name;
            } else {
              run._line('✓ ${c.name} passed');
            }
        }
        if (failed != null) break;
      }
    } on Object catch (e, st) {
      _log.warning('Checks of ${plan.projectId} failed', e, st);
      failed ??= 'checks';
    }
    if (run._cancelled || failed != null) {
      if (!run._cancelled) {
        await _commitStatus(
          plan,
          'failure',
          checksStatusDescription(passed: false, failedCheck: failed, where: Platform.localHostname),
        );
        run._line('Not deploying: $failed failed.');
      } else {
        run._line('Deploy cancelled.');
      }
      await _removeWorktree(clone, worktree);
      await _finishRow(id, run._cancelled ? LocalDeployStatus.cancelled : LocalDeployStatus.failed, 1);
      if (_active[_slot(plan)] == id) _active.remove(_slot(plan));
      run._end(run._cancelled ? 130 : 1);
      return;
    }
    await _commitStatus(
      plan,
      'success',
      checksStatusDescription(passed: true, where: Platform.localHostname),
    );
    final started = await _startDeploy(run, recipe, worktree, secrets);
    switch (started) {
      case Err(:final error):
        run._line('Deploy failed to start: ${error.message}');
        await _removeWorktree(clone, worktree);
        await _finishRow(id, LocalDeployStatus.failed, null);
        if (_active[_slot(plan)] == id) _active.remove(_slot(plan));
        run._end(1);
      case Ok(:final value):
        await _follow(run, value, id, clone, worktree);
    }
  }

  /// Records the GitHub deployment and starts the recipe's command.
  Future<AppResult<TerminalSession>> _startDeploy(
    _LocalRun run,
    DeployRecipe recipe,
    String worktree,
    Map<String, String> secrets,
  ) async {
    final plan = run.plan;
    final created = await _createDeployment(plan, kLocalDeploySource, Platform.localHostname);
    if (created case Err(:final error)) return Err(error);
    final depId = created.valueOrNull!;
    run._recorded(depId, recipe.command);
    await (_db.update(_db.localDeployRuns)..where((r) => r.id.equals(_active[_slot(plan)] ?? ''))).write(
      LocalDeployRunsCompanion(githubDeploymentId: Value(depId)),
    );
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
    if (session case Err(:final error)) {
      await _setStatus(plan.repo, depId, 'failure', "Couldn't start the deploy command");
      return Err(error);
    }
    return session;
  }

  /// Creates the GitHub deployment of [plan]; fails when GitHub resolved the
  /// ref to another commit (it moved meanwhile).
  Future<AppResult<int>> _createDeployment(LocalDeployPlan plan, String source, String where) async {
    final created = await _gh.post('/repos/${plan.repo.fullName}/deployments', {
      'ref': plan.ref,
      'environment': plan.environment.name,
      'description': 'Deploy from $where with WorkPulse',
      'auto_merge': false,
      'required_contexts': <String>[],
      'production_environment': plan.environment == VaultEnv.prod,
      'payload': {'source': source, 'sha': plan.sha, 'host': where},
    });
    switch (created) {
      case Ok(value: final Map<String, Object?> d) when d['id'] is int:
        final id = d['id']! as int;
        if (d['sha'] case final String s when s != plan.sha) {
          await _setStatus(plan.repo, id, 'failure', '${plan.ref} moved before the deploy started');
          return Err(ConflictFailure('${plan.ref} moved on GitHub while preparing the deploy; try again'));
        }
        return Ok(id);
      case Ok():
        return const Err(UnknownFailure("GitHub didn't create the deployment"));
      case Err(:final error):
        return Err(UnknownFailure("Couldn't record the deployment on GitHub: ${error.message}"));
    }
  }

  /// Best effort: the `workpulse/checks` commit status of [plan]'s commit.
  Future<void> _commitStatus(LocalDeployPlan plan, String state, String description) async {
    final r = await _gh.post('/repos/${plan.repo.fullName}/statuses/${plan.sha}', {
      'state': state,
      'context': kChecksStatusContext,
      'description': description.length > 140 ? description.substring(0, 140) : description,
    });
    if (r case Err(:final error)) _log.warning('Commit status $state: ${error.message}');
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
    await _finishDeploy(run, code, id, () => _removeWorktree(clone, worktree), Platform.localHostname);
  }

  /// Sets the deployment's final status from [code], cleans up and ends [run].
  Future<void> _finishDeploy(
    _LocalRun run,
    int code,
    String id,
    Future<void> Function() cleanUp,
    String where,
  ) async {
    final plan = run.plan;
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
      if (run.deploymentId case final d?) {
        await _setStatus(
          plan.repo,
          d,
          status == LocalDeployStatus.success ? 'success' : 'failure',
          switch (status) {
            LocalDeployStatus.success => 'Deployed from $where',
            LocalDeployStatus.cancelled => 'Cancelled on $where',
            _ => 'Failed on $where (exit code $code)',
          },
        );
      }
      await cleanUp();
      await _finishRow(id, status, code);
      await _prune(plan.projectId);
    } on Object catch (e, st) {
      _log.warning('Deploy ${plan.projectId}: finishing failed', e, st);
    } finally {
      if (_active[_slot(plan)] == id) _active.remove(_slot(plan));
      onRecorded?.call(plan.projectId);
      run._end(code == 0 && run._cancelled ? 130 : code);
    }
  }

  // --- run on a runner host -------------------------------------------------------

  /// Sends a tar of the commit and the secrets (stdin) to [host] over SSH and
  /// runs the checks and the deploy in a throwaway container there
  /// ([hostDeployCommand]). The output arrives when the command ends.
  Future<AppResult<LocalDeployRun>> _startOnHost(
    LocalDeployPlan plan,
    RunnerHost host,
    bool runChecks,
  ) async {
    final ssh = _ssh;
    final servers = _servers;
    if (ssh == null || servers == null) {
      return const Err(UnknownFailure('Deploying on a runner host is not available here'));
    }
    final project = await _project(plan.projectId);
    if (project?.isPublic ?? false) {
      return const Err(
        ConflictFailure('Runner hosts only run private repos: deploy from this machine instead'),
      );
    }
    final serverId = host.serverId;
    final server = serverId == null
        ? null
        : (await servers.watchServers().first).where((s) => s.id == serverId).firstOrNull;
    if (server == null) return Err(NotFoundFailure('${host.name} has no server profile to connect with'));
    final secretsR = await _secrets(plan);
    if (secretsR case Err(:final error)) return Err(error);
    final secrets = secretsR.valueOrNull!;

    final clone = _expand(plan.localPath);
    final tar = await _gitBytes(['archive', '--format=tar', plan.sha], clone);
    if (tar == null) return Err(UnknownFailure("Couldn't pack ${plan.ref} (${plan.shortSha}) from $clone"));

    final id = _newId();
    _active[_slot(plan)] = id;
    await _insertRow(id, plan, null);
    final run = _LocalRun(plan, secrets.values.toList(), where: host.name);
    unawaited(_runOnHost(run, plan, host, server, ssh, tar, secrets, runChecks, id));
    return Ok(run);
  }

  Future<void> _runOnHost(
    _LocalRun run,
    LocalDeployPlan plan,
    RunnerHost host,
    ServerProfile server,
    SshConnector ssh,
    List<int> tar,
    Map<String, String> secrets,
    bool runChecks,
    String id,
  ) async {
    final checks = runChecks ? plan.recipe.checks : const <RecipeCheck>[];
    // GitHub records the deploy up front: the output only arrives at the end.
    final created = await _createDeployment(plan, kHostDeploySource, host.name);
    if (created case Err(:final error)) {
      run._line(error.message);
      await _finishRow(id, LocalDeployStatus.failed, null);
      if (_active[_slot(plan)] == id) _active.remove(_slot(plan));
      run._end(1);
      return;
    }
    final depId = created.valueOrNull!;
    run._recorded(depId, plan.recipe.command);
    await (_db.update(
      _db.localDeployRuns,
    )..where((r) => r.id.equals(id))).write(LocalDeployRunsCompanion(githubDeploymentId: Value(depId)));
    await _setStatus(plan.repo, depId, 'in_progress', 'Running on ${host.name}');
    if (checks.isNotEmpty) {
      await _commitStatus(plan, 'pending', 'Running ${checks.length} check(s) on ${host.name}');
    }
    onRecorded?.call(plan.projectId);
    run._line('Sending ${plan.shortSha} to ${host.name}; checks and deploy run in a container there…');

    final r = await ssh.exec(
      server,
      hostDeployCommand(
        id: id,
        script: containerScript(checks: checks, command: plan.recipe.command, runChecks: checks.isNotEmpty),
        env: {'DEPLOY_ENV': plan.environment.name, 'DEPLOY_REF': plan.ref, 'CI': 'true'},
      ),
      timeout: hostDeployTimeout,
      stdin: hostDeployStdin(secrets, tar),
    );
    var code = 1;
    final lines = <String>[];
    switch (r) {
      case Err(:final error):
        run._line("Couldn't run it on ${host.name}: ${error.message}");
      case Ok(:final value):
        code = value.exitCode ?? 1;
        lines.addAll(const LineSplitter().convert('${value.stdout}${value.stderr}'));
        for (final l in lines) {
          if (l.startsWith(kCheckMarker)) {
            run._line('▸ Check ${l.substring(kCheckMarker.length)}');
          } else if (l.startsWith(kCheckFailedMarker)) {
            run._line('✗ ${l.substring(kCheckFailedMarker.length)} failed');
          } else if (l == kDeployMarker) {
            run._line('\$ ${plan.recipe.command}');
          } else {
            run._lineMasked(l);
          }
        }
    }
    final outcome = readHostDeployOutput(lines);
    if (checks.isNotEmpty) {
      final passed = outcome.deployStarted;
      await _commitStatus(
        plan,
        passed ? 'success' : 'failure',
        checksStatusDescription(passed: passed, failedCheck: outcome.failedCheck, where: host.name),
      );
    }
    await _finishDeploy(run, code, id, () async {}, host.name);
  }

  /// [args] of git as raw bytes (null when it fails).
  Future<List<int>?> _gitBytes(List<String> args, String dir) async {
    try {
      final r = await Process.run(
        git,
        args,
        workingDirectory: dir,
        stdoutEncoding: null,
        environment: const {'GIT_TERMINAL_PROMPT': '0', 'LC_ALL': 'C'},
      );
      return r.exitCode == 0 ? r.stdout as List<int> : null;
    } on ProcessException {
      return null;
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
  _LocalRun(this.plan, List<String> secrets, {required String where}) : _masker = SecretLineMasker(secrets) {
    _line(
      'Deploying ${plan.repo.fullName} ${plan.ref} (${plan.shortSha}) to ${plan.environment.name} on $where',
    );
  }

  @override
  final LocalDeployPlan plan;

  @override
  int? deploymentId;

  final SecretLineMasker _masker;
  final _output = StreamController<String>();
  final _exit = Completer<int>();
  TerminalSession? _session;
  var _cancelled = false;

  @override
  Stream<String> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  void _recorded(int id, String command) {
    deploymentId = id;
    _line('Recorded as GitHub deployment $id');
    _line('\$ $command');
  }

  void _line(String line) {
    if (!_output.isClosed) _output.add(line);
  }

  void _lineMasked(String line) => _masker.add('$line\n').forEach(_line);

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
