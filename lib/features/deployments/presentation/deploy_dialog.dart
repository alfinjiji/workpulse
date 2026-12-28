import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import '../../settings/presentation/bind_server_dialog.dart';
import '../../settings/presentation/settings_page.dart';
import '../../vault/presentation/vault_controller.dart';
import 'deployments_providers.dart';
import 'running_deploys.dart';

/// Why This machine is off for a project without a recipe in its clone.
const kNoLocalClone = 'No local clone of this project: set its folder in Settings → Accounts & projects';

/// Why GitHub-hosted is off for a project whose overflow policy is Never.
const kHostedNotAllowed = "This project's overflow policy is Never (Settings → Pipelines)";

/// Why Runner host (direct) is off for a public repo.
const kHostPublicRepo = 'Runner hosts only run private repos';

/// Why Runner host (direct) is off without a reachable host.
const kNoDirectHost = 'No online runner host with a server profile to connect to';

/// The runner host a direct deploy of [project] runs on: an online host
/// with a server profile, a pinned one when the project is pinned.
RunnerHost? directDeployHost(PipelineProject project, List<RunnerHost> hosts, DateTime now) {
  final ok = [
    for (final h in hosts)
      if (h.serverId != null && h.health(now) == HostHealth.online) h,
  ];
  if (project.hostMode == HostMode.pinned) {
    return ok.where((h) => project.pinnedHostIds.contains(h.id)).firstOrNull;
  }
  return ok.firstOrNull;
}

/// Opens the Deploy dialog for [project]. Completes with where the deploy
/// runs once one was started (null: cancelled). A deploy from this machine
/// is already showing in a Terminal tab then.
///
/// [initialRef], [initialEnv] and [initialTarget] fill it in (e.g. to deploy
/// a failed run's commit again from this machine); This machine is only
/// preselected when it can be picked. [mustRunChecks]: the recipe's checks
/// run even when GitHub's passed (handed over by Sync prod).
Future<DeployTarget?> showDeployDialog(
  BuildContext context,
  PipelineProject project, {
  String? projectName,
  String? initialRef,
  VaultEnv? initialEnv,
  DeployTarget? initialTarget,
  bool mustRunChecks = false,
}) {
  // Read the recipe again: one read before a merge would offer old
  // environments and variables.
  ProviderScope.containerOf(context, listen: false).invalidate(deployRecipeProvider(project.projectId));
  return showDialog<DeployTarget>(
    context: context,
    builder: (_) => DeployDialog(
      project: project,
      projectName: projectName,
      initialRef: initialRef,
      initialEnv: initialEnv,
      initialTarget: initialTarget,
      mustRunChecks: mustRunChecks,
    ),
  );
}

/// Whether a runner host that may take [project]'s deploys is online (not
/// gated): any `wp-deploy` host for the pool, a pinned host when pinned.
/// GitHub-hosted-only projects never wait for a host.
bool deployHostOnline(PipelineProject project, List<RunnerHost> hosts, DateTime now) =>
    switch (project.hostMode) {
      HostMode.hostedOnly => true,
      HostMode.pinned => hosts.any(
        (h) => project.pinnedHostIds.contains(h.id) && h.health(now) == HostHealth.online,
      ),
      HostMode.pool || HostMode.labels => hosts.any(
        (h) =>
            h.health(now) == HostHealth.online &&
            (h.labels.contains('wp-deploy') || (h.status?.capability.classes.contains('wp-deploy') ?? false)),
      ),
    };

/// Dispatches the repo's `deploy.yml`, or runs its `.workpulse/deploy.yml`
/// on this machine: environment, ref (with its head commit and CI state)
/// and where it runs. This machine is picked by default when no allowed
/// runner host is online. Prod asks for a typed "prod" while Settings →
/// Confirm prod is on, and follows the same check gate as Sync prod
/// ([decideCheckGate]). Errors show inline.
class DeployDialog extends ConsumerStatefulWidget {
  const DeployDialog({
    super.key,
    required this.project,
    this.projectName,
    this.environments,
    this.initialRef,
    this.initialEnv,
    this.initialTarget,
    this.mustRunChecks = false,
  });

  final PipelineProject project;
  final String? projectName;

  /// Prefills the ref (else the default branch).
  final String? initialRef;

  /// Preselects the environment, when offered.
  final VaultEnv? initialEnv;

  /// Preselects where it runs, when that can be picked.
  final DeployTarget? initialTarget;

  /// Sync prod decided the recipe's checks must run before this deploy.
  final bool mustRunChecks;

  /// The environments offered; null: the local recipe's
  /// (`.workpulse/deploy.yml`), else staging and prod.
  final List<VaultEnv>? environments;

  @override
  ConsumerState<DeployDialog> createState() => _DeployDialogState();
}

class _DeployDialogState extends ConsumerState<DeployDialog> {
  late final CiProvider _ci;
  late final bool _confirmProd;
  final _ref = TextEditingController();
  final _confirm = TextEditingController();

  /// The picked environment (null: the first offered).
  VaultEnv? _picked;

  /// Where the user chose to run it; null: the default ([_runOn]).
  DeployTarget? _runOnPicked;

  /// The looked-up head of [_ref] (null while looking or before).
  AppResult<RefHead>? _head;
  var _looking = true;
  Timer? _debounce;
  var _lookup = 0;

  var _busy = false;
  String? _error;

  /// This machine's check of the chosen env and ref (null while checking).
  AppResult<LocalDeployPlan>? _plan;
  var _planning = false;
  String? _plannedKey;

  /// The key [_plan] was checked for.
  String? _planKeyDone;
  var _planSeq = 0;

  static const _defaultEnvs = [VaultEnv.staging, VaultEnv.prod];

  /// The local recipe of the project, if one was read (null while loading,
  /// without one, or when it doesn't parse).
  DeployRecipe? get _recipe => ref.read(deployRecipeProvider(_id)).value?.valueOrNull;

  /// Why the local recipe couldn't be used, shown as a hint.
  String? get _recipeError => switch (ref.read(deployRecipeProvider(_id))) {
    AsyncData(value: Err(:final error)) => error.message,
    AsyncError(:final error) => '$error',
    _ => null,
  };

  List<VaultEnv> get _envs {
    final fromRecipe = [
      for (final e in _recipe?.environments ?? const <VaultEnv>[])
        if (_defaultEnvs.contains(e)) e,
    ];
    return widget.environments ?? (fromRecipe.isEmpty ? _defaultEnvs : fromRecipe);
  }

  VaultEnv get _env => _envs.contains(_picked) ? _picked! : _envs.first;

  /// Why This machine can't be picked; null when it can.
  String? get _laptopReason {
    final r = ref.read(deployRecipeProvider(_id));
    final clone = ref.read(deployHasCloneProvider(_id));
    if (r.isLoading || clone.isLoading) return 'Reading .workpulse/deploy.yml…';
    // The recipe may come from GitHub, but the deploy runs in a worktree of
    // the local clone.
    if (clone.value != true) return kNoLocalClone;
    if (_recipe != null) return null;
    if (_recipeError case final e?) return e;
    // No recipe found, but the clone is there: the deployer fetches origin
    // and reads the recipe at the deployed commit, so let its check (the
    // plan) say whether that commit has one.
    return null;
  }

  RunnerHost? get _directHost {
    final hosts = ref.read(runnerHostsProvider).value ?? const <RunnerHost>[];
    return directDeployHost(widget.project, hosts, DateTime.now());
  }

  bool get _publicRepo =>
      (ref.read(projectsProvider).value ?? const <Project>[])
          .where((p) => p.id == _id)
          .firstOrNull
          ?.isPublic ??
      false;

  /// Why Runner host (direct) can't be picked; null when it can.
  String? get _hostReason {
    if (_laptopReason case final r?) return r;
    if (_publicRepo) return kHostPublicRepo;
    return _directHost == null ? kNoDirectHost : null;
  }

  bool get _hostOnline {
    final hosts = ref.read(runnerHostsProvider).value;
    // Unknown yet: don't move the default.
    return hosts == null || deployHostOnline(widget.project, hosts, DateTime.now());
  }

  DeployTarget get _runOn =>
      _runOnPicked ??
      switch (widget.initialTarget) {
        DeployTarget.laptop when _laptopReason == null => DeployTarget.laptop,
        DeployTarget.host when _hostReason == null => DeployTarget.host,
        DeployTarget.hosted when _hostedAllowed => DeployTarget.hosted,
        _ =>
          defaultTargetWithoutMinutes(
                minutes: ref.read(actionsMinutesValueProvider),
                laptopAvailable: _laptopReason == null,
                hostAvailable: _hostReason == null,
              ) ??
              (!_hostOnline && _laptopReason == null ? DeployTarget.laptop : DeployTarget.pool),
      };
  bool get _laptop => _runOn == DeployTarget.laptop;

  /// Runs the recipe without GitHub Actions (this machine or a host).
  bool get _direct => _runOn == DeployTarget.laptop || _runOn == DeployTarget.host;

  /// The commit a direct deploy was checked for isn't the one the ref was
  /// looked up at: the branch moved in between.
  bool get _moved {
    final head = _head?.valueOrNull?.sha, planned = _plan?.valueOrNull?.sha;
    return _direct && head != null && planned != null && head != planned;
  }

  /// What the checks allow; null while the ref or this machine's plan isn't
  /// known. Only checks read for the very commit that deploys count.
  CheckGate? get _gate {
    if (_looking || _head == null) return null;
    final plan = _direct ? _plan?.valueOrNull : null;
    if (_direct && plan == null) return null;
    return _gateOf(_env, plan, _moved ? null : _head?.valueOrNull);
  }

  /// The gate for deploying [head] to [env]: directly with [plan], or
  /// through GitHub Actions without one.
  CheckGate _gateOf(VaultEnv env, LocalDeployPlan? plan, RefHead? head) => decideCheckGate(
    environment: env,
    checks: head?.checks ?? const BoardChecks(state: CiState.none, unread: true),
    direct: plan != null,
    hasRecipeChecks: plan?.recipe.checks.isNotEmpty ?? false,
    mustRunChecks: widget.mustRunChecks,
  );

  bool get _hostedAllowed => widget.project.overflow is! NeverOverflow;
  bool get _needsTypedProd => _env == VaultEnv.prod && _confirmProd;
  String get _id => widget.project.projectId;

  @override
  void initState() {
    super.initState();
    _ci = ref.read(ciProviderProvider);
    _confirmProd = ref.read(confirmProdProvider);
    _picked = widget.initialEnv;
    if (widget.initialRef case final r? when r.trim().isNotEmpty) {
      _ref.text = r.trim();
      // After the first frame: _lookUp calls setState.
      unawaited(Future.microtask(_lookUp));
    } else {
      unawaited(_loadDefaultBranch());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ref.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _loadDefaultBranch() async {
    final r = await _ci.defaultBranch(_id);
    if (!mounted) return;
    // Something typed meanwhile wins.
    if (_ref.text.isEmpty) _ref.text = r.valueOrNull ?? 'main';
    await _lookUp();
  }

  void _refChanged(String _) {
    _debounce?.cancel();
    _lookup++; // a lookup of the old text doesn't count any more
    setState(() {
      _head = null;
      _looking = _ref.text.trim().isNotEmpty;
      _error = null;
    });
    _debounce = Timer(const Duration(milliseconds: 400), _lookUp);
  }

  Future<void> _lookUp() async {
    final name = _ref.text.trim();
    final n = ++_lookup;
    if (name.isEmpty) {
      setState(() => _looking = false);
      return;
    }
    setState(() => _looking = true);
    final r = await _ci.refHead(_id, name);
    if (!mounted || n != _lookup) return;
    setState(() {
      _head = r;
      _looking = false;
    });
  }

  bool get _refUnknown => _head?.errorOrNull is NotFoundFailure;

  bool get _canDeploy =>
      !_busy &&
      !_looking &&
      _ref.text.trim().isNotEmpty &&
      !_refUnknown &&
      (_gate?.allows ?? false) &&
      (!_direct || (!_planning && _planKeyDone == _plannedKey && (_plan?.valueOrNull?.canStart ?? false))) &&
      (!_needsTypedProd || _confirm.text.trim() == 'prod') &&
      ref.read(activeDeployProvider((_id, _env))) == null;

  /// Looks the ref, its checks and this machine up again.
  Future<void> _checkAgain() {
    _debounce?.cancel();
    setState(() {
      _head = null;
      _plannedKey = null;
      _error = null;
    });
    return _lookUp();
  }

  /// Reads the checks of the commit about to go to prod once more: they may
  /// have failed since the dialog opened. Null: it can't start any more.
  Future<CheckGate?> _prodGate(String name, LocalDeployPlan? plan) async {
    final checked = _head?.valueOrNull?.sha;
    final again = await _ci.refHead(_id, plan?.sha ?? name);
    if (!mounted) return null;
    final head = again.valueOrNull;
    final moved = head != null && head.sha != checked;
    setState(() {
      _head = again;
      if (moved) _error = '$name moved to another commit: check it and deploy again';
    });
    final gate = _gateOf(VaultEnv.prod, plan, head);
    return !moved && gate.allows ? gate : null;
  }

  /// What a check of This machine depends on; a new key checks again.
  String _planKey(bool unlocked, List<DeploySecretBinding> bindings) =>
      '${_env.name}|${_ref.text.trim()}|$unlocked|${bindings.join(',')}';

  /// Checks This machine for the chosen env and ref (recipe at the ref,
  /// bindings, vault).
  Future<void> _checkLaptop(String key) async {
    _plannedKey = key;
    final n = ++_planSeq;
    final name = _ref.text.trim();
    setState(() {
      _planning = true;
      _plan = null;
    });
    final r = await ref.read(localDeployerProvider).plan(widget.project, _env, ref: name);
    if (!mounted || n != _planSeq) return;
    setState(() {
      _plan = r;
      _planKeyDone = key;
      _planning = false;
    });
  }

  Future<void> _deploy() async {
    if (!_canDeploy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final target = _runOn;
    // Taken once: the recipe or hosts may refresh while this waits.
    final env = _env;
    final name = _ref.text.trim();
    final plan = _direct ? _plan?.valueOrNull : null;
    var gate = _gate;
    if (env == VaultEnv.prod) {
      gate = await _prodGate(name, plan);
      if (!mounted) return;
      if (gate == null) {
        setState(() => _busy = false);
        return;
      }
    }
    final sha = env == VaultEnv.prod ? _head?.valueOrNull?.sha : null;
    final AppResult<Object?> r;
    if (target == DeployTarget.laptop || target == DeployTarget.host) {
      final host = target == DeployTarget.host ? _directHost : null;
      if (target == DeployTarget.host && host == null) {
        setState(() {
          _busy = false;
          _error = kNoDirectHost;
        });
        return;
      }
      final run = await ref
          .read(localDeployerProvider)
          .run(plan!, runChecks: gate != CheckGate.passed, host: host);
      if (run case Ok(:final value)) {
        unawaited(ref.read(runningDeploysProvider.notifier).startLocal(value, label: _name));
      }
      r = run;
    } else {
      r = await _ci.dispatchDeploy(_id, env, ref: name, sha: sha, runOn: target);
      if (r.isOk) ref.read(runningDeploysProvider.notifier).watchDispatch(_id, env, label: _name);
    }
    if (!mounted) return;
    switch (r) {
      case Ok():
        Navigator.of(context).pop(target);
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  void _pickRunOn(DeployTarget t) => setState(() {
    _runOnPicked = t;
    _error = null;
  });

  /// Settings → Pipelines → deploy secrets, on this project and environment.
  void _openBindings() {
    final router = GoRouter.maybeOf(context);
    ref.read(settingsTabProvider.notifier).select(SettingsTab.pipelines);
    ref.read(deploySecretsFocusProvider.notifier).focus(_id, _env);
    Navigator.of(context).pop();
    router?.go(AppRoute.settings.path);
  }

  /// Binds the server-connection variables in [names] to a server profile
  /// (picked, or added on the spot); the check runs again once bound.
  Future<void> _connectServer(List<String> names) async {
    final env = _env;
    final choice = await showBindServerDialog(context, projectId: _id, environment: env, names: names);
    if (choice == null || !mounted) return;
    final store = ref.read(deploySecretBindingStoreProvider);
    for (final MapEntry(key: name, value: field) in choice.fields.entries) {
      final r = await store.bind(
        DeploySecretBinding.server(
          projectId: _id,
          environment: env,
          envVar: name,
          serverId: choice.serverId,
          field: field,
        ),
      );
      if (!mounted) return;
      if (r case Err(:final error)) {
        setState(() => _error = error.message);
        return;
      }
    }
  }

  String get _name => widget.projectName ?? widget.project.repo.name;

  void _openVault() {
    final router = GoRouter.maybeOf(context);
    Navigator.of(context).pop();
    router?.go(AppRoute.vault.path);
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds once the recipe and hosts are read; the getters read them.
    ref.watch(deployRecipeProvider(_id));
    ref.watch(deployHasCloneProvider(_id));
    ref.watch(runnerHostsProvider);
    ref.watch(projectsProvider);
    final minutes = ref.watch(actionsMinutesValueProvider);
    final unlocked = ref.watch(vaultSessionProvider.select((s) => s.unlocked));
    final bindings = ref.watch(deploySecretBindingsProvider(_id)).value ?? const <DeploySecretBinding>[];
    final laptopReason = _laptopReason;
    final hostReason = _hostReason;
    final minutesNote = switch (minutes) {
      null => '',
      final m when m.exhausted => ' · Actions minutes used up',
      final m => ' · ${m.left} Actions min left',
    };
    if (_direct && !_looking && !_refUnknown && _ref.text.trim().isNotEmpty) {
      final key = _planKey(unlocked, bindings);
      if (key != _plannedKey) {
        _plannedKey = key;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _plannedKey == key) unawaited(_checkLaptop(key));
        });
      }
    }
    final prod = _env == VaultEnv.prod;
    final name = _name;
    final running = ref.watch(activeDeployProvider((_id, _env)));
    return Semantics(
      key: const Key('deploy.dialog'),
      scopesRoute: true,
      explicitChildNodes: true,
      namesRoute: true,
      label: 'Deploy $name',
      child: AppDialog(
        title: 'Deploy $name',
        width: 560,
        subtitle: Text(
          widget.project.repo.fullName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.mono.copyWith(color: AppColors.textMuted),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const FieldLabel('Environment'),
            if (_envs.length == 1)
              Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(
                  key: const Key('deploy.dialog.env.fixed'),
                  label: _env.name,
                  fg: prod ? AppColors.prodText : AppColors.textStrong,
                  bg: prod ? AppColors.prodBg : AppColors.navActive,
                ),
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: Segmented<VaultEnv>(
                  key: const Key('deploy.dialog.env'),
                  semanticLabel: 'Environment',
                  options: {for (final e in _envs) e: e.name},
                  value: _env,
                  selectedBg: prod ? AppColors.prodBg : AppColors.navActive,
                  selectedFg: prod ? AppColors.prodText : AppColors.textStrong,
                  onChanged: _busy
                      ? (_) {}
                      : (e) => setState(() {
                          _picked = e;
                          _error = null;
                        }),
                ),
              ),
            if (_recipeError case final e?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  "Couldn't read the deploy recipe, offering staging and prod: $e",
                  key: const Key('deploy.dialog.recipeError'),
                  style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                ),
              )
            else if (widget.environments == null && _recipe != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _envs.length == 1
                      ? 'The only environment in .workpulse/deploy.yml'
                      : 'Environments from .workpulse/deploy.yml',
                  key: const Key('deploy.dialog.recipeHint'),
                  style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                ),
              ),
            if (running != null && !_busy) ...[
              const SizedBox(height: 12),
              _RunningBanner(deploy: running, name: name),
            ],
            const SizedBox(height: 18),
            const FieldLabel('Ref'),
            TextField(
              key: const Key('deploy.dialog.ref'),
              controller: _ref,
              enabled: !_busy,
              style: AppText.mono.copyWith(fontSize: 13),
              decoration: const InputDecoration(hintText: 'Branch, tag or commit SHA'),
              onChanged: _refChanged,
              onSubmitted: (_) => _deploy(),
            ),
            const SizedBox(height: 8),
            _HeadLine(head: _head, looking: _looking),
            const SizedBox(height: 18),
            const FieldLabel('Run on'),
            _RunOnOption(
              key: const Key('deploy.dialog.runOn.pool'),
              title: 'Host pool',
              text: widget.project.hostMode == HostMode.hostedOnly
                  ? 'Where RUNS_ON_DEPLOY points (this project uses GitHub-hosted runners only)'
                  : _hostOnline
                  ? 'A wp-deploy runner on your runner hosts$minutesNote'
                  : 'No allowed runner host is online: the deploy waits for one$minutesNote',
              icon: Icons.dns_outlined,
              selected: _runOn == DeployTarget.pool,
              onTap: _busy ? null : () => _pickRunOn(DeployTarget.pool),
            ),
            _RunOnOption(
              key: const Key('deploy.dialog.runOn.hosted'),
              title: 'GitHub-hosted',
              text:
                  'ubuntu-24.04 for this deploy only: RUNS_ON_DEPLOY is switched, then put back$minutesNote',
              icon: Icons.cloud_outlined,
              selected: _runOn == DeployTarget.hosted,
              disabledReason: _hostedAllowed ? null : kHostedNotAllowed,
              onTap: _busy ? null : () => _pickRunOn(DeployTarget.hosted),
            ),
            _RunOnOption(
              key: const Key('deploy.dialog.runOn.laptop'),
              title: 'This machine',
              text:
                  "Runs the repo's .workpulse/deploy.yml here in a terminal, with secrets from the vault; "
                  'recorded on GitHub',
              icon: Icons.laptop_outlined,
              selected: _laptop,
              disabledReason: laptopReason,
              onTap: _busy ? null : () => _pickRunOn(DeployTarget.laptop),
            ),
            _RunOnOption(
              key: const Key('deploy.dialog.runOn.host'),
              title: 'Runner host (direct)',
              text:
                  'Runs .workpulse/deploy.yml on ${_directHost?.name ?? 'a runner host'} over SSH, '
                  'no Actions minutes; recorded on GitHub',
              icon: Icons.terminal,
              selected: _runOn == DeployTarget.host,
              disabledReason: hostReason,
              onTap: _busy ? null : () => _pickRunOn(DeployTarget.host),
            ),
            if (_direct)
              _LaptopCheck(
                plan: _plan,
                checksPassed: _gate == CheckGate.passed,
                checking: _planning || _looking,
                onBind: _busy ? null : _openBindings,
                onConnect: _busy ? null : _connectServer,
                onUnlock: _busy ? null : _openVault,
              ),
            if (prod && !_refUnknown && _gate != null)
              _GateNote(
                gate: _gate!,
                moved: _moved,
                failing: _head?.valueOrNull?.checks.failing,
                onCheckAgain: _busy ? null : _checkAgain,
              ),
            if (_needsTypedProd) ...[
              const SizedBox(height: 14),
              _ProdConfirm(controller: _confirm, busy: _busy, onChanged: () => setState(() {})),
            ],
            if (_error case final e?) ...[
              const SizedBox(height: 14),
              Container(
                key: const Key('deploy.dialog.error'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A1619),
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: AppColors.dangerBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, size: 16, color: AppColors.dangerText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        e,
                        style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        footer: Row(
          children: [
            Expanded(
              child: _busy
                  ? Row(
                      key: const Key('deploy.dialog.busy'),
                      children: [
                        const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            switch (_runOn) {
                              DeployTarget.hosted =>
                                'Switching to GitHub-hosted, dispatching, switching back…',
                              DeployTarget.laptop => 'Checking out, recording on GitHub, starting…',
                              DeployTarget.host => 'Packing the commit, connecting to the host…',
                              DeployTarget.pool => 'Dispatching…',
                            },
                            maxLines: 2,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                      ],
                    )
                  // The full error is at the end of the body, which may be
                  // scrolled out of view: say it beside the buttons too.
                  : _error != null
                  ? Row(
                      key: const Key('deploy.dialog.footerError'),
                      children: [
                        const Icon(Icons.error_outline, size: 16, color: AppColors.dangerText),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Tooltip(
                            message: _error!,
                            child: Text(
                              "Didn't start: ${_error!}",
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                            ),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              key: const Key('deploy.dialog.submit'),
              style: prod
                  ? FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white)
                  : null,
              onPressed: _canDeploy ? _deploy : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_busy)
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  else
                    const Icon(Icons.rocket_launch_outlined, size: 16),
                  const SizedBox(width: 8),
                  Text(_busy ? 'Starting…' : 'Deploy to ${_env.name}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A deploy to the chosen environment hasn't finished: another can't start
/// until it does.
class _RunningBanner extends ConsumerWidget {
  const _RunningBanner({required this.deploy, required this.name});

  final ActiveDeploy deploy;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    key: const Key('deploy.dialog.running'),
    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
    decoration: BoxDecoration(
      color: AppColors.navActive,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      children: [
        const Icon(Icons.hourglass_top, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'A ${deploy.environment.name} deploy of $name is still running '
            '(${deploy.isLocal ? 'from this machine' : 'on GitHub'}, started ${formatRelative(deploy.startedAt)}). '
            'Another can start once it ends.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          key: const Key('deploy.dialog.running.view'),
          onPressed: () {
            final view = ref.read(runningDeploysProvider.notifier).view;
            final nav = Navigator.of(context);
            final outer = nav.context;
            nav.pop();
            unawaited(view(outer, deploy));
          },
          child: const Text('View deploy'),
        ),
      ],
    ),
  );
}

/// The chosen ref's head commit and CI state, or why there is none.
class _HeadLine extends StatelessWidget {
  const _HeadLine({required this.head, required this.looking});

  final AppResult<RefHead>? head;
  final bool looking;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final Widget child = switch (head) {
      _ when looking => const Text('Looking up the ref…', style: muted),
      null => const SizedBox.shrink(),
      Err(:final error) => Text(
        error.message,
        style: TextStyle(
          fontSize: 12,
          color: error is NotFoundFailure ? AppColors.dangerText : AppColors.textMuted,
        ),
      ),
      Ok(value: final h) => Row(
        children: [
          Text(h.shortSha, style: AppText.mono.copyWith(color: AppColors.textBody)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              h.message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(width: 8),
          _CiChip(h.checks),
        ],
      ),
    };
    return SizedBox(
      key: const Key('deploy.dialog.head'),
      height: 22,
      child: Align(alignment: Alignment.centerLeft, child: child),
    );
  }
}

class _CiChip extends StatelessWidget {
  const _CiChip(this.checks);
  final BoardChecks checks;

  @override
  Widget build(BuildContext context) {
    final state = checks.state;
    final (label, color) = switch (state) {
      CiState.passed => ('CI passed', AppColors.success),
      CiState.failed => ('CI failed', AppColors.danger),
      CiState.running => ('CI running', AppColors.accent),
      CiState.none when checks.unread => ('CI unknown', AppColors.idle),
      CiState.none when checks.notStarted => ('CI not run', AppColors.idle),
      CiState.none => ('No CI runs', AppColors.idle),
    };
    return Row(
      key: Key('deploy.dialog.ci.${state.name}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusDot(color, size: 6),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      ],
    );
  }
}

/// One choice of where the deploy runs.
class _RunOnOption extends StatelessWidget {
  const _RunOnOption({
    super.key,
    required this.title,
    required this.text,
    required this.icon,
    required this.selected,
    this.onTap,
    this.disabledReason,
  });

  final String title;
  final String text;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  /// Set: shown greyed out with this as its tooltip.
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final enabled = disabledReason == null && onTap != null;
    final fg = disabledReason != null ? AppColors.idle : AppColors.text;
    final tile = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? AppColors.navActive : AppColors.input,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: selected ? AppColors.accent.withValues(alpha: .7) : AppColors.borderInput),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: enabled ? onTap : null,
          child: Semantics(
            inMutuallyExclusiveGroup: true,
            checked: selected,
            enabled: enabled,
            button: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    size: 18,
                    color: selected ? AppColors.accent : AppColors.idle,
                  ),
                  const SizedBox(width: 10),
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg),
                        ),
                        Text(
                          disabledReason ?? text,
                          style: TextStyle(
                            fontSize: 12,
                            color: disabledReason != null ? AppColors.textFaint : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return disabledReason == null ? tile : Tooltip(message: disabledReason, child: tile);
  }
}

/// Why the commit's checks stop a prod deploy (there is no override), or
/// that nothing checked it. Empty when the gate needs no explaining.
class _GateNote extends StatelessWidget {
  const _GateNote({required this.gate, required this.moved, this.failing, this.onCheckAgain});

  final CheckGate gate;
  final bool moved;
  final String? failing;
  final VoidCallback? onCheckAgain;

  @override
  Widget build(BuildContext context) {
    final text = switch (gate) {
      CheckGate.passed || CheckGate.runChecks => null,
      _ when moved => 'The ref moved to another commit while this was open. Check again before deploying.',
      CheckGate.unchecked =>
        'No checks ran for this commit, and a deploy through GitHub Actions '
            "can't run the recipe's checks first. This machine and Runner host (direct) can.",
      CheckGate.failed =>
        "Can't deploy to prod: checks failed on this commit"
            '${failing == null ? '' : ' ($failing)'}. Fix them first.',
      CheckGate.running => "Can't deploy to prod yet: checks are still running on this commit.",
      CheckGate.unread =>
        "Can't deploy to prod: GitHub's checks on this commit couldn't all be read, "
            'so one may have failed.',
      CheckGate.nothingToRun =>
        "Can't deploy to prod: GitHub didn't run checks and $kDeployRecipePath has none, "
            'so nothing can verify this commit. Add checks to the recipe.',
      CheckGate.needsDirect =>
        "Can't deploy to prod this way: the recipe's checks must run first. "
            'Pick This machine or Runner host (direct).',
    };
    if (text == null) return const SizedBox.shrink();
    final blocked = !gate.allows;
    final color = blocked ? AppColors.dangerText : AppColors.textMuted;
    return Container(
      key: Key('deploy.dialog.gate.${gate.name}'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: blocked ? AppColors.prodBg.withValues(alpha: .4) : AppColors.navActive,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: blocked ? AppColors.dangerBorder : AppColors.border),
      ),
      child: Row(
        children: [
          Icon(blocked ? Icons.block : Icons.info_outline, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
          ),
          if (blocked && gate != CheckGate.needsDirect) ...[
            const SizedBox(width: 8),
            TextButton(
              key: const Key('deploy.dialog.gate.again'),
              onPressed: onCheckAgain,
              child: const Text('Check again'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Red box asking to type "prod" before a production deploy.
class _ProdConfirm extends StatelessWidget {
  const _ProdConfirm({required this.controller, required this.busy, required this.onChanged});

  final TextEditingController controller;
  final bool busy;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.prodBg.withValues(alpha: .5),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.danger),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.prodText),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'This deploys to PRODUCTION. Type prod to confirm.',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.prodText),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('deploy.dialog.confirm'),
          controller: controller,
          enabled: !busy,
          autocorrect: false,
          style: AppText.mono.copyWith(fontSize: 13),
          decoration: const InputDecoration(hintText: 'prod'),
          onChanged: (_) => onChanged(),
        ),
      ],
    ),
  );
}

/// This machine's check: the commit and command, or what blocks it (missing
/// bindings with a way to bind them, a locked vault, a recipe problem).
class _LaptopCheck extends StatelessWidget {
  const _LaptopCheck({
    required this.plan,
    required this.checking,
    this.checksPassed = false,
    this.onBind,
    this.onConnect,
    this.onUnlock,
  });

  final AppResult<LocalDeployPlan>? plan;

  /// GitHub already passed the commit: the recipe's checks are skipped.
  final bool checksPassed;
  final bool checking;
  final VoidCallback? onBind;

  /// Binds the given server-connection variables to a server profile.
  final void Function(List<String> names)? onConnect;
  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    const danger = TextStyle(fontSize: 12, color: AppColors.dangerText);
    final List<Widget> children = switch (plan) {
      _ when checking => const [Text('Checking the recipe at this ref…', style: muted)],
      null => const [],
      Err(:final error) => [Text(error.message, key: const Key('deploy.dialog.laptop.error'), style: danger)],
      Ok(value: final p) => [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: p.shortSha,
                style: AppText.mono.copyWith(color: AppColors.textBody),
              ),
              const TextSpan(text: '  '),
              TextSpan(
                text: p.recipe.command,
                style: AppText.mono.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
          key: const Key('deploy.dialog.laptop.command'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
        if (p.recipe.checks.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            checksPassed
                ? 'Checks skipped: GitHub CI already passed this commit'
                : 'Runs first, deploys only if all pass: ${p.recipe.checks.map((c) => c.name).join(', ')}',
            key: const Key('deploy.dialog.laptop.checks'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
        ],
        if (p.missingBindings case final missing when missing.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Nothing bound for ${p.environment.name}:',
            key: const Key('deploy.dialog.laptop.missing'),
            style: danger,
          ),
          Padding(
            padding: const EdgeInsets.only(left: 10, top: 2),
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              children: [
                for (final n in missing)
                  Text(
                    n,
                    key: Key('deploy.dialog.laptop.missing.$n'),
                    style: AppText.mono.copyWith(fontSize: 12, color: AppColors.dangerText),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ([
                    for (final n in missing)
                      if (ServerSecretField.guess(n) != null) n,
                  ]
                  case final server when server.isNotEmpty)
                FilledButton.icon(
                  key: const Key('deploy.dialog.laptop.connect'),
                  onPressed: onConnect == null ? null : () => onConnect!(server),
                  icon: const Icon(Icons.dns_outlined, size: 16),
                  label: Text(
                    server.length == missing.length
                        ? 'Connect a server'
                        : 'Connect a server (${server.length})',
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('deploy.dialog.laptop.bind'),
                onPressed: onBind,
                icon: const Icon(Icons.link, size: 16),
                label: const Text('Set values'),
              ),
            ],
          ),
        ] else if (p.needsVault && p.vaultLocked) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'The vault is locked: unlock it to read the deploy secrets',
                  key: Key('deploy.dialog.laptop.locked'),
                  style: danger,
                ),
              ),
              OutlinedButton.icon(
                key: const Key('deploy.dialog.laptop.unlock'),
                onPressed: onUnlock,
                icon: const Icon(Icons.lock_open, size: 16),
                label: const Text('Unlock vault'),
              ),
            ],
          ),
        ] else
          Text(
            p.recipe.env.isEmpty
                ? 'No secrets needed'
                : 'Injects ${p.recipe.env.join(', ')} from the vault, with DEPLOY_ENV and DEPLOY_REF',
            key: const Key('deploy.dialog.laptop.ready'),
            style: muted,
          ),
      ],
    };
    return Padding(
      key: const Key('deploy.dialog.laptop'),
      padding: const EdgeInsets.fromLTRB(38, 0, 0, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}
