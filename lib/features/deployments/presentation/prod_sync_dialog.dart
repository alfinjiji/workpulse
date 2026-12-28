import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'deploy_widgets.dart';
import 'deployments_page.dart';
import 'deployments_providers.dart';
import 'running_deploys.dart';

/// The pipeline project of [project], turning pipelines on for it first when
/// they are off (the Release board shows every linked repo).
Future<PipelineProject?> ensurePipelineProject(WidgetRef ref, Project project) async {
  final repo = project.repo;
  if (repo == null) return null;
  final existing = (ref.read(pipelineProjectsProvider).value ?? const <PipelineProject>[])
      .where((p) => p.projectId == project.id)
      .firstOrNull;
  if (existing != null && existing.enabled) return existing;
  final saved = await ref
      .read(pipelineProjectStoreProvider)
      .save(
        (existing ?? PipelineProject(projectId: project.id, repo: repo, enabled: true)).copyWith(
          enabled: true,
        ),
      );
  return saved.valueOrNull;
}

/// How the Sync prod dialog ended.
sealed class ProdSyncOutcome {
  const ProdSyncOutcome();
}

/// The deploy started (its progress shows on the board and in Terminal).
class ProdSyncStarted extends ProdSyncOutcome {
  const ProdSyncStarted(this.sha);
  final String sha;
}

/// Something on this machine needs fixing first (secrets, vault): open the
/// full Deploy dialog at the pinned commit.
class ProdSyncOpenDeploy extends ProdSyncOutcome {
  const ProdSyncOpenDeploy(this.pipeline, this.sha, {this.mustRunChecks = false});
  final PipelineProject pipeline;
  final String sha;

  /// The gate decided the recipe's checks must run before this deploy.
  final bool mustRunChecks;
}

/// Sync prod to main: pins the default branch's newest commit, gates it
/// ([decideProdSync]) and deploys exactly that commit from this machine.
/// Null when cancelled.
Future<ProdSyncOutcome?> showProdSyncDialog(BuildContext context, Project project) =>
    showDialog<ProdSyncOutcome>(
      context: context,
      builder: (_) => ProdSyncDialog(project: project),
    );

/// Opens the dialog for [project] and follows up on its outcome.
Future<void> syncProd(BuildContext context, WidgetRef ref, Project project) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final outcome = await showProdSyncDialog(context, project);
  if (!context.mounted) return;
  switch (outcome) {
    case ProdSyncStarted(:final sha):
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('prodSync.started'),
            content: Text('Syncing ${project.name} prod to ${ProdSyncDecision.shortOf(sha)}'),
          ),
        );
    case ProdSyncOpenDeploy(:final pipeline, :final sha, :final mustRunChecks):
      await openDeploy(
        context,
        ref,
        pipeline,
        initialRef: sha,
        initialEnv: VaultEnv.prod,
        initialTarget: DeployTarget.laptop,
        mustRunChecks: mustRunChecks,
      );
    case null:
  }
  if (context.mounted) ref.invalidate(boardRowProvider(project.id));
}

class ProdSyncDialog extends ConsumerStatefulWidget {
  const ProdSyncDialog({super.key, required this.project});

  final Project project;

  @override
  ConsumerState<ProdSyncDialog> createState() => _ProdSyncDialogState();
}

class _ProdSyncDialogState extends ConsumerState<ProdSyncDialog> {
  final _confirm = TextEditingController();
  late final bool _needsTypedProd;
  late final LocalDeployer _deployer;
  late final ReleaseBoardSource _board;

  bool _loading = true;
  bool _busy = false;
  String? _error;
  AppFailure? _loadError;
  ProdSyncDecision? _decision;
  String? _message;
  PipelineProject? _pipeline;
  AppResult<LocalDeployPlan>? _plan;

  @override
  void initState() {
    super.initState();
    _needsTypedProd = ref.read(confirmProdProvider);
    _deployer = ref.read(localDeployerProvider);
    _board = ref.read(releaseBoardSourceProvider);
    unawaited(_load());
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  /// Reads the board fresh (never the cached row: the head must be current),
  /// decides, and checks this machine can deploy the pinned commit.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
      _plan = null;
      _error = null;
    });
    final snap = await _board.load(widget.project);
    if (!mounted) return;
    if (snap case Err(:final error)) {
      setState(() {
        _loading = false;
        _loadError = error;
      });
      return;
    }
    final decision = decideProdSync(snap.valueOrNull!);
    setState(() => _decision = decision);
    final sha = decision.sha;
    if (sha != null) {
      final head = await ref.read(ciProviderProvider).refHead(widget.project.id, sha);
      if (!mounted) return;
      setState(() => _message = head.valueOrNull?.message);
    }
    if (decision.canSync && sha != null) {
      final pipeline = await ensurePipelineProject(ref, widget.project);
      if (!mounted) return;
      _pipeline = pipeline;
      AppResult<LocalDeployPlan> plan = pipeline == null
          ? const Err(NotFoundFailure('This project has no GitHub repo'))
          : await _deployer.plan(pipeline, VaultEnv.prod, ref: sha);
      // The pin: whatever the clone thinks, only the decided commit deploys.
      if (plan case Ok(:final value) when value.sha != sha) {
        plan = Err<LocalDeployPlan, AppFailure>(
          ConflictFailure('$sha resolved to ${value.shortSha} on this machine; try again'),
        );
      }
      // The decision read the recipe on the branch; this one is at the commit.
      if (plan case Ok(:final value) when decision.runChecksLocally) {
        if (noProdChecksReason(VaultEnv.prod, value.recipe) case final why?) {
          plan = Err<LocalDeployPlan, AppFailure>(ConflictFailure(why));
        }
      }
      if (!mounted) return;
      setState(() => _plan = plan);
    }
    setState(() => _loading = false);
  }

  bool get _confirmed => !_needsTypedProd || _confirm.text.trim() == 'prod';

  bool get _canStart =>
      !_loading &&
      !_busy &&
      (_decision?.canSync ?? false) &&
      (_plan?.valueOrNull?.canStart ?? false) &&
      _confirmed;

  Future<void> _start() async {
    final plan = _plan?.valueOrNull;
    final decision = _decision;
    if (!_canStart || plan == null || decision == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    // The checks may have failed since the dialog opened: read them again
    // for this exact commit.
    final head = await ref.read(ciProviderProvider).refHead(widget.project.id, plan.sha);
    if (!mounted) return;
    final gate = decideCheckGate(
      environment: VaultEnv.prod,
      checks: head.valueOrNull?.checks ?? const BoardChecks(state: CiState.none, unread: true),
      direct: true,
      hasRecipeChecks: plan.recipe.checks.isNotEmpty,
      mustRunChecks: decision.runChecksLocally,
    );
    if (!gate.allows) {
      setState(() {
        _busy = false;
        _error =
            "The checks on ${plan.shortSha} changed or couldn't be read since this opened, so it wasn't "
            'deployed. Close this and try again.';
      });
      return;
    }
    final run = await _deployer.run(plan, runChecks: gate != CheckGate.passed);
    if (!mounted) return;
    switch (run) {
      case Ok(:final value):
        unawaited(ref.read(runningDeploysProvider.notifier).startLocal(value, label: widget.project.name));
        Navigator.of(context).pop(ProdSyncStarted(plan.sha));
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  /// The full Deploy dialog at the pinned commit (binding secrets, unlocking
  /// the vault).
  void _openDeployDialog() {
    final pipeline = _pipeline;
    final decision = _decision;
    final sha = decision?.sha;
    if (pipeline == null || decision == null || sha == null) return;
    Navigator.of(context).pop(ProdSyncOpenDeploy(pipeline, sha, mustRunChecks: decision.runChecksLocally));
  }

  @override
  Widget build(BuildContext context) {
    final d = _decision;
    return Dialog(
      key: const Key('prodSync.dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xxl)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(project: widget.project),
              const SizedBox(height: 18),
              if (_loadError case final e?)
                _Banner(
                  key: const Key('prodSync.loadError'),
                  tone: _Tone.danger,
                  text: "Couldn't read ${widget.project.repo?.fullName ?? 'the repo'}: ${e.message}",
                  action: TextButton(onPressed: _load, child: const Text('Retry')),
                )
              else if (d == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                _Drift(decision: d),
                const SizedBox(height: 18),
                ..._steps(d),
              ],
              if (_error case final e?) ...[
                const SizedBox(height: 12),
                _Banner(key: const Key('prodSync.error'), tone: _Tone.danger, text: e),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      d?.summary ?? 'Reading ${widget.project.repo?.fullName ?? ''}…',
                      key: const Key('prodSync.summary'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    key: const Key('prodSync.cancel'),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('prodSync.start'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.danger,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AppColors.borderStrong,
                    ),
                    onPressed: _canStart ? _start : null,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.rocket_launch_outlined, size: 16),
                    label: Text(d?.runChecksLocally ?? false ? 'Verify & sync prod' : 'Sync prod'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _steps(ProdSyncDecision d) {
    final short = d.shortSha ?? '—';
    final upToDate = d.verdict == ProdSyncVerdict.upToDate;
    final blockedBeforeGate = switch (d.verdict) {
      ProdSyncVerdict.notSetUp || ProdSyncVerdict.prodNotInRecipe || ProdSyncVerdict.noHead => true,
      _ => false,
    };
    // 1. Pin.
    final pin = _Step(
      key: const Key('prodSync.step.pin'),
      number: 1,
      title: 'Pin ${d.branch}',
      state: d.sha == null ? _StepState.blocked : _StepState.done,
      child: d.sha == null
          ? Text(d.summary, style: _danger)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: short,
                        style: AppText.mono.copyWith(color: AppColors.textStrong),
                      ),
                      if (_message case final m? when m.isNotEmpty) TextSpan(text: '  $m'),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.textBody),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  d.sha!,
                  key: const Key('prodSync.sha'),
                  style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textFaint),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Deployed by commit, never by branch name: if main moves on meanwhile, this exact commit '
                  'still goes out.',
                  style: _muted,
                ),
              ],
            ),
    );
    // 2. Verify.
    final (verifyState, verifyText, verifyStyle) = switch (d.verdict) {
      ProdSyncVerdict.deploy => (_StepState.done, 'Checks passed for $short', _muted),
      ProdSyncVerdict.verifyLocally => (
        _StepState.warn,
        d.checksRefused
            ? "GitHub Actions didn't start the checks (minutes or spending limit). "
                  '${d.checkCount} check(s) from .workpulse/deploy.yml run on this machine first; '
                  'the deploy only starts if every one passes.'
            : 'No CI ran for $short. ${d.checkCount} check(s) from .workpulse/deploy.yml run on this '
                  'machine first; the deploy only starts if every one passes.',
        _warn,
      ),
      ProdSyncVerdict.ciRunning => (
        _StepState.blocked,
        'Checks are still running on $short. Sync once they pass.',
        _muted,
      ),
      ProdSyncVerdict.ciFailed => (
        _StepState.blocked,
        'Checks failed${d.failing == null ? '' : ' (${d.failing})'}. Fix main first: a failing check is never '
            'retried on this machine to get around it.',
        _danger,
      ),
      ProdSyncVerdict.cannotVerify => (
        _StepState.blocked,
        d.checksUnread
            ? "Couldn't read all of GitHub's checks on $short, so one may have failed. "
                  'Close this, refresh the board and try again.'
            : "GitHub didn't run checks and .workpulse/deploy.yml has none, so nothing can verify $short. "
                  'Add checks to the recipe.',
        _danger,
      ),
      ProdSyncVerdict.upToDate => (_StepState.done, 'Prod already runs $short', _muted),
      _ => (_StepState.pending, d.summary, _muted),
    };
    final verify = _Step(
      key: const Key('prodSync.step.verify'),
      number: 2,
      title: 'Verify',
      state: blockedBeforeGate ? _StepState.pending : verifyState,
      child: Text(verifyText, key: const Key('prodSync.verify'), style: verifyStyle),
    );
    // 3. This machine.
    final plan = _plan;
    final Widget machine = switch (plan) {
      _ when !d.canSync => Text(upToDate ? 'Nothing to deploy' : 'Waiting for verification', style: _muted),
      null => const Text('Checking this machine…', style: _muted),
      Err(:final error) => Text(error.message, key: const Key('prodSync.plan.error'), style: _danger),
      Ok(value: final p) when p.blocker != null => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.blocker!, key: const Key('prodSync.plan.blocker'), style: _warn),
          const SizedBox(height: 6),
          OutlinedButton(
            key: const Key('prodSync.openDeploy'),
            onPressed: _openDeployDialog,
            child: const Text('Fix in the Deploy dialog'),
          ),
        ],
      ),
      Ok(value: final p) => Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: p.recipe.command,
              style: AppText.mono.copyWith(color: AppColors.textSecondary),
            ),
            TextSpan(text: '   ${p.recipe.env.length} secret(s) from the vault, masked in the log'),
          ],
        ),
        key: const Key('prodSync.plan.command'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
    };
    final machineState = switch (plan) {
      _ when !d.canSync => _StepState.pending,
      null => _StepState.running,
      Err() => _StepState.blocked,
      Ok(value: final p) => p.canStart ? _StepState.done : _StepState.warn,
    };
    final deploy = _Step(
      key: const Key('prodSync.step.machine'),
      number: 3,
      title: 'Deploy from this machine',
      state: machineState,
      child: machine,
    );
    // 4. Confirm.
    final confirm = _Step(
      key: const Key('prodSync.step.confirm'),
      number: 4,
      title: 'Confirm production',
      state: !d.canSync
          ? _StepState.pending
          : _confirmed
          ? _StepState.done
          : _StepState.active,
      last: true,
      child: !_needsTypedProd
          ? const Text('Production confirmation is off (Settings)', style: _muted)
          : TextField(
              key: const Key('prodSync.confirm'),
              controller: _confirm,
              enabled: d.canSync && !_busy,
              autocorrect: false,
              style: AppText.mono.copyWith(fontSize: 13),
              decoration: const InputDecoration(hintText: 'Type prod to confirm', isDense: true),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _start(),
            ),
    );
    return [pin, verify, deploy, confirm];
  }
}

const _muted = TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.4);
const _warn = TextStyle(fontSize: 12, color: Color(0xFFF2C86B), height: 1.4);
const _danger = TextStyle(fontSize: 12, color: AppColors.dangerText, height: 1.4);

class _Header extends StatelessWidget {
  const _Header({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: AppColors.prodBg, borderRadius: BorderRadius.circular(AppRadii.lg)),
        child: const Icon(Icons.sync_rounded, color: AppColors.prodText, size: 20),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Sync production to main', style: AppText.dialogTitle),
            const SizedBox(height: 2),
            Text(
              '${project.name} · ${project.repo?.fullName ?? ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: AppColors.prodBg, borderRadius: BorderRadius.circular(AppRadii.sm)),
        child: const Text(
          'PRODUCTION',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: .8,
            color: AppColors.prodText,
          ),
        ),
      ),
    ],
  );
}

/// prod's commit → main's head, and how far apart they are.
class _Drift extends StatelessWidget {
  const _Drift({required this.decision});

  final ProdSyncDecision decision;

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final upToDate = d.verdict == ProdSyncVerdict.upToDate || d.behindBy == 0;
    final behind = d.behindBy;
    final (label, colors) = upToDate
        ? ('Up to date', ciLook(CiState.passed).$2)
        : behind == null
        ? ('Behind', publishLook(PublishState.inReview))
        : ('$behind commit${behind == 1 ? '' : 's'} behind', publishLook(PublishState.inReview));
    Widget side(String caption, String? sha) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(caption, style: AppText.overline.copyWith(color: AppColors.textFaint)),
          const SizedBox(height: 4),
          Text(
            sha == null ? 'no good deploy yet' : ProdSyncDecision.shortOf(sha),
            style: sha == null
                ? const TextStyle(fontSize: 13, color: AppColors.textFaint)
                : AppText.mono.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textStrong,
                  ),
          ),
        ],
      ),
    );
    return Container(
      key: const Key('prodSync.drift'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.column,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          side('PRODUCTION', d.prodSha),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                const Icon(Icons.arrow_back_rounded, size: 18, color: AppColors.textMuted),
                const SizedBox(height: 4),
                Container(
                  key: const Key('prodSync.behind'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: colors.bg, borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: colors.fg),
                  ),
                ),
              ],
            ),
          ),
          side(d.branch.toUpperCase(), d.sha),
        ],
      ),
    );
  }
}

enum _StepState { pending, active, running, done, warn, blocked }

enum _Tone { danger }

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.tone, required this.text, this.action});

  final _Tone tone;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.prodBg.withValues(alpha: .4),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.dangerBorder),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, size: 16, color: AppColors.dangerText),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: _danger)),
        ?action,
      ],
    ),
  );
}

/// One numbered step with a status marker and a rail to the next.
class _Step extends StatelessWidget {
  const _Step({
    super.key,
    required this.number,
    required this.title,
    required this.state,
    required this.child,
    this.last = false,
  });

  final int number;
  final String title;
  final _StepState state;
  final Widget child;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (state) {
      _StepState.done => (AppColors.success, Icons.check_rounded),
      _StepState.warn => (AppColors.warning, Icons.priority_high_rounded),
      _StepState.blocked => (AppColors.danger, Icons.close_rounded),
      _StepState.active => (AppColors.accent, null),
      _StepState.running => (AppColors.accent, null),
      _StepState.pending => (AppColors.borderStrong, null),
    };
    final marker = Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: icon == null ? Colors.transparent : color.withValues(alpha: .18),
        border: Border.all(color: color, width: 1.5),
      ),
      child: state == _StepState.running
          ? SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: color))
          : icon == null
          ? Text(
              '$number',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: state == _StepState.pending ? AppColors.textFaint : color,
              ),
            )
          : Icon(icon, size: 14, color: color),
    );
    return Semantics(
      label: 'Step $number, $title: ${state.name}',
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Column(
              children: [
                marker,
                if (!last)
                  Expanded(
                    child: Container(
                      width: 1.5,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: state == _StepState.done
                          ? AppColors.success.withValues(alpha: .5)
                          : AppColors.border,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : 16, top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: state == _StepState.pending ? AppColors.textMuted : AppColors.textStrong,
                      ),
                    ),
                    const SizedBox(height: 4),
                    child,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
