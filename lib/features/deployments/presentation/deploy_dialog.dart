import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import 'deployments_providers.dart';

/// Laptop deploys arrive with #53.
const kLaptopDeployLater = 'Deploying from this machine is coming soon';

/// Why GitHub-hosted is off for a project whose overflow policy is Never.
const kHostedNotAllowed = "This project's overflow policy is Never (Settings → Pipelines)";

/// Opens the Deploy dialog for [project]. Completes with true once a deploy
/// was dispatched.
Future<bool> showDeployDialog(BuildContext context, PipelineProject project, {String? projectName}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => DeployDialog(project: project, projectName: projectName),
    ) ??
    false;

/// Dispatches the repo's `deploy.yml`: environment, ref (with its head
/// commit and CI state) and where it runs. Prod asks for a typed "prod"
/// while Settings → Confirm prod is on. Errors show inline.
class DeployDialog extends ConsumerStatefulWidget {
  const DeployDialog({super.key, required this.project, this.projectName, this.environments});

  final PipelineProject project;
  final String? projectName;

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
  var _runOn = DeployTarget.pool;

  /// The looked-up head of [_ref] (null while looking or before).
  AppResult<RefHead>? _head;
  var _looking = true;
  Timer? _debounce;
  var _lookup = 0;

  var _busy = false;
  String? _error;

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
  bool get _hostedAllowed => widget.project.overflow is! NeverOverflow;
  bool get _needsTypedProd => _env == VaultEnv.prod && _confirmProd;
  String get _id => widget.project.projectId;

  @override
  void initState() {
    super.initState();
    _ci = ref.read(ciProviderProvider);
    _confirmProd = ref.read(confirmProdProvider);
    unawaited(_loadDefaultBranch());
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
      _runOn != DeployTarget.laptop &&
      (!_needsTypedProd || _confirm.text.trim() == 'prod');

  Future<void> _deploy() async {
    if (!_canDeploy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await _ci.dispatchDeploy(_id, _env, ref: _ref.text.trim(), runOn: _runOn);
    if (!mounted) return;
    switch (r) {
      case Ok():
        Navigator.of(context).pop(true);
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds once the recipe is read; the getters read it.
    ref.watch(deployRecipeProvider(_id));
    final prod = _env == VaultEnv.prod;
    final name = widget.projectName ?? widget.project.repo.name;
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
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Environments from .workpulse/deploy.yml',
                  key: Key('deploy.dialog.recipeHint'),
                  style: TextStyle(fontSize: 12, color: AppColors.textFaint),
                ),
              ),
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
                  : 'A wp-deploy runner on your runner hosts',
              icon: Icons.dns_outlined,
              selected: _runOn == DeployTarget.pool,
              onTap: _busy ? null : () => setState(() => _runOn = DeployTarget.pool),
            ),
            _RunOnOption(
              key: const Key('deploy.dialog.runOn.hosted'),
              title: 'GitHub-hosted',
              text: 'ubuntu-24.04 for this deploy only: RUNS_ON_DEPLOY is switched, then put back',
              icon: Icons.cloud_outlined,
              selected: _runOn == DeployTarget.hosted,
              disabledReason: _hostedAllowed ? null : kHostedNotAllowed,
              onTap: _busy ? null : () => setState(() => _runOn = DeployTarget.hosted),
            ),
            const _RunOnOption(
              key: Key('deploy.dialog.runOn.laptop'),
              title: 'This laptop',
              text: "Runs the repo's .workpulse/deploy.yml here with secrets from the vault",
              icon: Icons.laptop_outlined,
              selected: false,
              disabledReason: kLaptopDeployLater,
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
                            _runOn == DeployTarget.hosted
                                ? 'Switching to GitHub-hosted, dispatching, switching back…'
                                : 'Dispatching…',
                            maxLines: 2,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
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
                  const Icon(Icons.rocket_launch_outlined, size: 16),
                  const SizedBox(width: 8),
                  Text('Deploy to ${_env.name}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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
          _CiChip(h.ci),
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
  const _CiChip(this.state);
  final CiState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      CiState.passed => ('CI passed', AppColors.success),
      CiState.failed => ('CI failed', AppColors.danger),
      CiState.running => ('CI running', AppColors.accent),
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
