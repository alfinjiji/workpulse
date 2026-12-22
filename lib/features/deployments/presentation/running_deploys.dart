import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/router/router.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../terminal/presentation/terminal_controller.dart';
import 'deployments_providers.dart';
import 'run_details.dart';

/// The app's root [ScaffoldMessenger], so a toast can show from any screen
/// (a deploy that ends while another page is open).
final rootMessengerKeyProvider = Provider<GlobalKey<ScaffoldMessengerState>>(
  (_) => GlobalKey<ScaffoldMessengerState>(debugLabel: 'rootMessenger'),
);

/// A deploy of one project to one environment that hasn't finished: one
/// started here (this machine or a runner host, shown in a Terminal tab) or
/// one GitHub says is queued or running (GitHub Actions, another machine).
@immutable
class ActiveDeploy {
  const ActiveDeploy({
    required this.projectId,
    required this.environment,
    required this.startedAt,
    this.sha,
    this.run,
    this.tabId,
    this.logUrl,
  });

  final String projectId;
  final VaultEnv environment;
  final DateTime startedAt;

  /// The commit being deployed, when known.
  final String? sha;

  /// Started here: its Terminal tab shows it and Cancel stops it.
  final LocalDeployRun? run;
  final String? tabId;

  /// GitHub's log link (an Actions run, or the deployment's log).
  final Uri? logUrl;

  bool get isLocal => run != null;

  /// The Actions run id in [logUrl] (`…/actions/runs/123`), when it is one.
  int? get actionsRunId {
    final m = RegExp(r'/actions/runs/(\d+)').firstMatch(logUrl?.path ?? '');
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// It can be stopped from here: its own process, or its Actions run.
  bool get canCancel => isLocal || actionsRunId != null;
}

/// Deploys started from this app, by `projectId/env`, until they end. A
/// toast says how each ended, whichever screen is open then.
class RunningDeploys extends Notifier<Map<String, ActiveDeploy>> {
  /// GitHub Actions deploys sent from here, watched until they end.
  final _dispatched = <String, ({String label, DateTime at, bool seenActive})>{};
  final _subs = <String, ProviderSubscription<AsyncValue<List<Deployment>>>>{};

  static String key(String projectId, VaultEnv env) => '$projectId/${env.name}';

  @override
  Map<String, ActiveDeploy> build() {
    ref.onDispose(() {
      for (final s in _subs.values) {
        s.close();
      }
      _subs.clear();
    });
    return const {};
  }

  /// Shows [run] in a new Terminal tab and tracks it until it exits.
  Future<void> startLocal(LocalDeployRun run, {required String label}) async {
    final plan = run.plan;
    final k = key(plan.projectId, plan.environment);
    final tab = await ref.read(terminalTabsProvider.notifier).openDeploy(run);
    if (!ref.mounted) return;
    state = {
      ...state,
      k: ActiveDeploy(
        projectId: plan.projectId,
        environment: plan.environment,
        startedAt: DateTime.now(),
        sha: plan.sha,
        run: run,
        tabId: tab.id,
      ),
    };
    final code = await run.exitCode;
    if (!ref.mounted) return;
    state = {...state}..remove(k);
    ref.invalidate(boardRowProvider(plan.projectId));
    final env = plan.environment.name;
    _toast(
      code == 0
          ? '$label deployed to $env'
          : '$label deploy to $env ${code == 130 ? 'was cancelled' : 'failed'}',
      failed: code != 0,
      action: SnackBarAction(label: 'Open log', onPressed: () => _showTab(tab.id)),
    );
  }

  /// Watches a deploy just sent to GitHub Actions and says how it ended.
  void watchDispatch(String projectId, VaultEnv env, {required String label}) {
    final k = key(projectId, env);
    _dispatched[k] = (
      label: label,
      at: DateTime.now().subtract(const Duration(minutes: 1)),
      seenActive: false,
    );
    _subs.remove(k)?.close();
    _subs[k] = ref.listen(deploymentsProvider(projectId), (_, next) {
      final w = _dispatched[k];
      final list = next.value;
      if (w == null || list == null) return;
      final d = newestFor(list, env);
      if (d == null || d.createdAt.isBefore(w.at)) return;
      if (d.state.isActive) {
        _dispatched[k] = (label: w.label, at: w.at, seenActive: true);
        return;
      }
      if (!w.seenActive) return;
      _dispatched.remove(k);
      _subs.remove(k)?.close();
      ref.invalidate(boardRowProvider(projectId));
      _toast(
        d.state == DeploymentState.success
            ? '${w.label} deployed to ${env.name}'
            : '${w.label} deploy to ${env.name} failed',
        failed: d.state != DeploymentState.success,
        action: d.logUrl == null
            ? null
            : SnackBarAction(
                label: 'Open log',
                onPressed: () => ref.read(linkOpenerProvider).open(d.logUrl!),
              ),
      );
    }, fireImmediately: true);
  }

  void _showTab(String tabId) {
    final tabs = ref.read(terminalTabsProvider.notifier);
    if (ref.read(terminalTabsProvider).tabs.any((t) => t.id == tabId)) tabs.activate(tabId);
    ref.read(routerProvider).go(AppRoute.terminal.path);
  }

  void _toast(String text, {required bool failed, SnackBarAction? action}) {
    ref.read(rootMessengerKeyProvider).currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('deploy.ended'),
          content: Text(text),
          action: action,
          duration: Duration(seconds: failed ? 10 : 5),
        ),
      );
  }

  /// Opens what shows [d]: its Terminal tab, the Actions run's details, or
  /// GitHub's log page.
  Future<void> view(BuildContext context, ActiveDeploy d) async {
    if (d.tabId case final id?) return _showTab(id);
    final runId = d.actionsRunId;
    if (runId != null) {
      final run = (ref.read(runsProvider(d.projectId)).value ?? const <WorkflowRun>[])
          .where((r) => r.id == runId)
          .firstOrNull;
      if (run != null && context.mounted) return showRunDetails(context, d.projectId, run);
    }
    if (d.logUrl case final url?) await ref.read(linkOpenerProvider).open(url);
  }

  /// Stops [d]: its process, or its GitHub Actions run.
  Future<AppResult<void>> cancel(ActiveDeploy d) async {
    if (d.run case final run?) {
      await run.cancel();
      return const Ok(null);
    }
    final runId = d.actionsRunId;
    if (runId == null) return const Err(UnknownFailure("This deploy can't be stopped from here"));
    final r = await ref.read(ciProviderProvider).cancel(d.projectId, runId);
    if (r.isOk) unawaited(ref.read(ciProviderProvider).refresh(d.projectId));
    return r;
  }
}

final runningDeploysProvider = NotifierProvider<RunningDeploys, Map<String, ActiveDeploy>>(
  RunningDeploys.new,
);

/// The newest of [list] to [env] (GitHub's `production` counts as prod).
Deployment? newestFor(List<Deployment> list, VaultEnv env) {
  Deployment? newest;
  for (final d in list) {
    if (d.vaultEnv != env) continue;
    if (newest == null || d.createdAt.isAfter(newest.createdAt)) newest = d;
  }
  return newest;
}

/// The deploy of a project to an environment that hasn't finished, if any:
/// one started here, else GitHub's newest (the live deployments list,
/// else the Release board's last read).
final activeDeployProvider = Provider.family<ActiveDeploy?, (String, VaultEnv)>((ref, arg) {
  final (projectId, env) = arg;
  final local = ref.watch(runningDeploysProvider.select((m) => m[RunningDeploys.key(projectId, env)]));
  if (local != null) return local;
  final live = ref.watch(deploymentsProvider(projectId)).value;
  if (live != null) {
    final d = newestFor(live, env);
    if (d == null || !d.state.isActive) return null;
    final active = ActiveDeploy(
      projectId: projectId,
      environment: env,
      startedAt: d.createdAt,
      sha: d.sha,
      logUrl: d.logUrl,
    );
    // Kept loaded, so View deploy can open the run's details at once.
    if (active.actionsRunId != null) ref.watch(runsProvider(projectId));
    return active;
  }
  final snap = ref.watch(boardRowProvider(projectId)).value?.valueOrNull;
  final v = env == VaultEnv.prod ? snap?.prod : snap?.staging;
  if (v == null || !v.state.isActive) return null;
  return ActiveDeploy(projectId: projectId, environment: env, startedAt: v.at, sha: v.sha, logUrl: v.logUrl);
});

/// Every unfinished deploy of a project (staging, then prod).
final activeDeploysProvider = Provider.family<List<ActiveDeploy>, String>(
  (ref, projectId) => [
    for (final env in const [VaultEnv.staging, VaultEnv.prod])
      ?ref.watch(activeDeployProvider((projectId, env))),
  ],
);

/// Time since [since], ticking every second: `2m 14s`.
class ElapsedText extends StatefulWidget {
  const ElapsedText(this.since, {super.key, this.prefix = '', this.style});

  final DateTime since;
  final String prefix;
  final TextStyle? style;

  /// Off in widget tests, where a ticking clock would never settle.
  static bool tick = true;

  @override
  State<ElapsedText> createState() => _ElapsedTextState();
}

class _ElapsedTextState extends State<ElapsedText> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (!ElapsedText.tick) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    '${widget.prefix}${formatElapsed(DateTime.now().difference(widget.since))}',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: widget.style,
  );
}

/// Asks first when [d] deploys to prod, then stops it; says what happened.
Future<void> confirmCancelDeploy(BuildContext context, WidgetRef ref, ActiveDeploy d, String name) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (d.environment == VaultEnv.prod) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('deploy.cancel.confirm'),
        title: Text('Stop the prod deploy of $name?'),
        content: Text(
          d.isLocal
              ? 'The deploy command is stopped where it is: prod may be left half-updated until the next deploy.'
              : 'The GitHub Actions run is cancelled where it is: prod may be left half-updated until the next deploy.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep running')),
          FilledButton(
            key: const Key('deploy.cancel.ok'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Stop deploy'),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  final r = await ref.read(runningDeploysProvider.notifier).cancel(d);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: const Key('deploy.cancelled'),
        content: Text(switch (r) {
          Ok() => 'Stopping the ${d.environment.name} deploy of $name…',
          Err(:final error) => "Couldn't stop it: ${error.message}",
        }),
      ),
    );
}
