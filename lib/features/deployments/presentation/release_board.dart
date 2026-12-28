import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/link_opener.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'deployments_page.dart';
import 'deployments_providers.dart';
import 'prepare_repo_dialog.dart';
import 'prod_sync_dialog.dart';
import 'run_details.dart';
import 'running_deploys.dart';

/// How often the board reads GitHub again while it is shown.
const kBoardRefreshEvery = Duration(minutes: 5);

/// Every linked repo on one screen: checks on the default branch, what
/// staging and prod run, the newest release, images, packages and store
/// builds, and the Actions minutes left. Read from GitHub's REST API, so it
/// works with no Actions minutes at all.
class ReleaseBoard extends ConsumerStatefulWidget {
  const ReleaseBoard({super.key});

  @override
  ConsumerState<ReleaseBoard> createState() => _ReleaseBoardState();
}

class _ReleaseBoardState extends ConsumerState<ReleaseBoard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(kBoardRefreshEvery, (_) {
      if (mounted) refreshBoard(ref);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => asyncBody(
    ref.watch(boardProjectsProvider),
    what: 'linked repos',
    retry: () => ref.invalidate(projectsProvider),
    data: (projects, banner) => projects.isEmpty
        ? const StateMessage(
            key: Key('board.empty'),
            icon: Icons.link_off,
            title: 'No linked repos',
            text:
                'Link a GitHub repo in Settings → Accounts & projects to see its deploys and versions here.',
          )
        : _Board(projects: projects, banner: banner),
  );
}

/// Reads every row and the minutes again; completes once the rows are
/// read, with the repos that failed (`name: why`).
Future<List<String>> refreshBoard(WidgetRef ref) async {
  ref
    ..invalidate(boardRowProvider)
    ..invalidate(actionsMinutesProvider);
  final projects = ref.read(boardProjectsProvider).value ?? const <Project>[];
  final rows = await Future.wait([
    for (final p in projects)
      ref
          .read(boardRowProvider(p.id).future)
          .then(
            (r) => r.isOk ? null : '${p.name}: ${r.errorOrNull!.message}',
            onError: (Object e) => '${p.name}: $e',
          ),
  ]);
  return rows.nonNulls.toList();
}

class _Board extends ConsumerWidget {
  const _Board({required this.projects, this.banner});

  final List<Project> projects;
  final Widget? banner;

  // Repository · Checks · Staging · Production · Release · Image / package · Store · actions
  static const flex = [5, 4, 4, 4, 3, 4, 4, 3];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = [for (final p in projects) ref.watch(boardRowProvider(p.id)).value?.valueOrNull].nonNulls
        .toList();
    final minutes = ref.watch(actionsMinutesValueProvider);
    return Padding(
      padding: const EdgeInsets.only(left: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?banner,
          _Kpis(projects: projects.length, rows: rows),
          if (minutes != null && minutes.exhausted)
            Container(
              key: const Key('board.minutesOut'),
              margin: const EdgeInsets.fromLTRB(0, 0, 24, 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF2A2212),
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: Border.all(color: const Color(0xFF574516)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'GitHub Actions minutes are used up until ${_date(minutes.resetsOn)}. '
                      'Deploys run their checks on this machine or a runner host instead; nothing else to do.',
                      style: const TextStyle(fontSize: 13, color: Color(0xFFF2C86B)),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: TablePanel(
              key: const Key('board.table'),
              header: [
                headerCell('Repository', flex[0]),
                headerCell('Checks on main', flex[1]),
                headerCell('Staging', flex[2]),
                headerCell('Production', flex[3]),
                headerCell('Release', flex[4]),
                headerCell('Image / package', flex[5]),
                headerCell('Store', flex[6]),
                Expanded(flex: flex[7], child: const SizedBox.shrink()),
              ],
              body: ListView.separated(
                itemCount: projects.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (context, i) => BoardRow(project: projects[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _date(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}';
}

/// The four headline numbers.
class _Kpis extends ConsumerWidget {
  const _Kpis({required this.projects, required this.rows});

  final int projects;
  final List<RepoBoardSnapshot> rows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = BoardSummary.of(rows);
    final minutes = ref.watch(actionsMinutesProvider);
    final hosts = ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[];
    final now = DateTime.now();
    final online = hosts.where((h) => h.isOnline(now)).length;
    final m = minutes.value?.valueOrNull;
    final behind = [
      for (final r in rows)
        if ((r.prodBehindBy ?? 0) > 0 && (r.recipe?.environments.contains(VaultEnv.prod) ?? false))
          '${r.repo.name} (${r.prodBehindBy})',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 24, 12),
      child: LayoutBuilder(
        builder: (context, c) {
          final cards = [
            _Kpi(
              key: const Key('board.kpi.minutes'),
              label: 'Actions minutes left',
              value: m == null ? '—' : _thousands(m.left),
              suffix: m == null ? null : '/ ${_thousands(m.included)}',
              valueColor: m != null && m.exhausted ? AppColors.danger : null,
              meter: m?.usedFraction,
              note: switch (minutes) {
                AsyncData(value: Ok(value: final v)) => 'Resets ${_date(v.resetsOn)}',
                AsyncData(value: Err(:final error)) => "Couldn't read usage: ${error.message}",
                AsyncData(value: null) => 'Sign in to read billing usage',
                _ => 'Reading usage…',
              },
            ),
            _Kpi(
              key: const Key('board.kpi.hosts'),
              label: 'Runner hosts',
              value: '$online',
              suffix: hosts.isEmpty ? 'none added' : '/ ${hosts.length} online',
              note: hosts.isEmpty ? 'Add one in Settings → Pipelines' : 'Checks and deploys can run there',
            ),
            _Kpi(
              key: const Key('board.kpi.behind'),
              label: 'Prod behind main',
              value: '${behind.length}',
              valueColor: behind.isNotEmpty ? AppColors.warning : null,
              note: behind.isEmpty ? 'Prod runs the newest commit of main' : behind.join(', '),
            ),
            _Kpi(
              key: const Key('board.kpi.ready'),
              label: 'Repos ready',
              value: '${summary.ready}',
              suffix: '/ $projects',
              note: summary.ready == projects ? 'Every repo has a recipe' : 'Prepare the rest from their row',
            ),
          ];
          final perRow = c.maxWidth >= 900 ? 4 : 2;
          final w = (c.maxWidth - 12 * (perRow - 1)) / perRow;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [for (final k in cards) SizedBox(width: w, child: k)],
          );
        },
      ),
    );
  }
}

String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

class _Kpi extends StatelessWidget {
  const _Kpi({
    super.key,
    required this.label,
    required this.value,
    required this.note,
    this.suffix,
    this.valueColor,
    this.meter,
  });

  final String label;
  final String value;
  final String? suffix;
  final String note;
  final Color? valueColor;

  /// 0…1: a bar under the value.
  final double? meter;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: AppColors.column,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.xl),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: value,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: valueColor ?? AppColors.textStrong,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (suffix case final s?)
                TextSpan(
                  text: '  $s',
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                ),
            ],
          ),
        ),
        if (meter case final f?) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: f,
              minHeight: 4,
              backgroundColor: AppColors.borderStrong,
              color: f >= 1 ? AppColors.danger : AppColors.accent,
            ),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          note,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
        ),
      ],
    ),
  );
}

/// One repo's row: loading, its error with Retry, or its cells.
class BoardRow extends ConsumerWidget {
  const BoardRow({super.key, required this.project});

  final Project project;

  static const _flex = _Board.flex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = ref.watch(boardRowProvider(project.id));
    final color = ref.watch(projectColorProvider(project.id));
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final name = Expanded(
      flex: _flex[0],
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
            child: Text(
              project.name.isEmpty ? '?' : project.name[0].toUpperCase(),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: LabelChip.textOn(color)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text),
                ),
                Text(
                  project.repo!.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final Widget rest = switch (row) {
      AsyncData(value: Ok(value: final s)) => _Cells(project: project, snapshot: s),
      AsyncData(value: Err(error: final Object error)) || AsyncError(error: final Object error) => Expanded(
        flex: _flex.skip(1).fold(0, (a, b) => a + b),
        child: Row(
          children: [
            const Icon(Icons.error_outline, size: 14, color: AppColors.dangerText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "Couldn't read it: ${error is AppFailure ? error.message : error}",
                key: Key('board.row.${project.id}.error'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
              ),
            ),
            TextButton(
              onPressed: () => ref.invalidate(boardRowProvider(project.id)),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
      _ => Expanded(
        flex: _flex.skip(1).fold(0, (a, b) => a + b),
        child: const Text('Reading GitHub…', style: muted),
      ),
    };
    return Padding(
      key: Key('board.row.${project.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [name, const SizedBox(width: 8), rest]),
    );
  }
}

class _Cells extends ConsumerWidget {
  const _Cells({required this.project, required this.snapshot});

  final Project project;
  final RepoBoardSnapshot snapshot;

  static const _flex = _Board.flex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = snapshot;
    final id = project.id;
    final (ciLabel, ciColors) = s.checks.notRun && !s.checks.unread
        ? ('Not run', ciLook(CiState.none).$2)
        : s.checks.unread && s.checks.state == CiState.none
        ? ('Unknown', ciLook(CiState.none).$2)
        : ciLook(s.checks.state);
    final link = ref.read(linkOpenerProvider);
    final checks = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusPill(
          key: Key('board.row.$id.checks'),
          label: ciLabel,
          fg: ciColors.fg,
          bg: ciColors.bg,
          dot: ciColors.dot,
        ),
        if (s.checks.notStarted) ...[
          const SizedBox(height: 3),
          Tooltip(
            message:
                "GitHub didn't start some jobs: a payment failed or the Actions spending limit is reached. "
                'Click to open GitHub billing.',
            child: InkWell(
              key: Key('board.row.$id.billing'),
              onTap: () => link.open(kGitHubBillingUrl),
              child: Text(
                s.checks.state == CiState.passed ? 'by WorkPulse · billing' : 'Billing: jobs refused',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textFaint,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        ] else if (s.checks.state != CiState.none) ...[
          const SizedBox(height: 3),
          Text(
            [?s.checks.failing, s.checks.byWorkPulse ? 'by WorkPulse' : 'on GitHub'].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
          ),
        ],
      ],
    );
    final store = [
      for (final p in s.publish)
        if (p.target.kind.isStore) p,
    ];
    final packages = [
      for (final p in s.publish)
        if (!p.target.kind.isStore && p.target.kind != PublishKind.githubRelease) p,
    ];
    final releaseStatus = s.publish.where((p) => p.target.kind == PublishKind.githubRelease).firstOrNull;
    final envs = s.recipe?.environments ?? const <VaultEnv>[];
    final running = ref.watch(activeDeploysProvider(id));
    final staging = running.where((d) => d.environment == VaultEnv.staging).firstOrNull;
    final prod = running.where((d) => d.environment == VaultEnv.prod).firstOrNull;
    Widget cell(int i, Widget child) => Expanded(
      flex: _flex[i],
      child: Align(alignment: Alignment.centerLeft, child: child),
    );
    if (!s.isSetUp) {
      return Expanded(
        flex: _flex.skip(1).fold(0, (a, b) => a + b),
        child: Row(
          children: [
            Expanded(
              flex: _flex[1],
              child: Align(alignment: Alignment.centerLeft, child: checks),
            ),
            Expanded(
              flex: _flex.skip(2).take(5).fold(0, (a, b) => a + b),
              child: Text(
                s.recipeError ?? 'Not set up: no $kDeployRecipePath on ${s.defaultBranch} yet',
                key: Key('board.row.$id.notSetUp'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: s.recipeError == null ? AppColors.textFaint : AppColors.dangerText,
                ),
              ),
            ),
            cell(
              7,
              FilledButton(
                key: Key('board.row.$id.prepare'),
                onPressed: () => showPrepareRepoDialog(context, project),
                child: const Text('Prepare'),
              ),
            ),
          ],
        ),
      );
    }
    return Expanded(
      flex: _flex.skip(1).fold(0, (a, b) => a + b),
      child: Row(
        children: [
          cell(1, checks),
          cell(
            2,
            _EnvCell(
              key: Key('board.row.$id.staging'),
              version: s.staging,
              active: staging,
              tags: s.tagsBySha,
              notUsed: !envs.contains(VaultEnv.staging) && s.staging == null,
            ),
          ),
          cell(
            3,
            _EnvCell(
              key: Key('board.row.$id.prod'),
              version: s.prod,
              behind: s.prodBehind,
              behindMain: envs.contains(VaultEnv.prod) ? s.prodBehindBy : null,
              active: prod,
              tags: s.tagsBySha,
              notUsed: !envs.contains(VaultEnv.prod) && s.prod == null,
            ),
          ),
          cell(
            4,
            s.release == null
                ? const Text('—', style: TextStyle(color: AppColors.textFaint))
                : InkWell(
                    key: Key('board.row.$id.release'),
                    onTap: s.release?.url == null ? null : () => link.open(s.release!.url!),
                    child: _Version(
                      s.release!.tag,
                      note: releaseStatus?.detail,
                      colors: releaseStatus == null ? null : publishLook(releaseStatus.state),
                    ),
                  ),
          ),
          cell(5, _PublishList(key: Key('board.row.$id.packages'), statuses: packages)),
          cell(6, _PublishList(key: Key('board.row.$id.store'), statuses: store)),
          cell(
            7,
            running.isNotEmpty
                ? _Deploying(id: id, name: project.name, deploy: running.first)
                : s.upToDate
                ? _UpToDate(id: id, onRedeploy: () => deployFromBoard(context, ref, project))
                : _syncable(ref, s)
                ? _SyncActions(id: id, project: project, decision: decideProdSync(s))
                : OutlinedButton(
                    key: Key('board.row.$id.deploy'),
                    onPressed: () => deployFromBoard(context, ref, project),
                    child: const Text('Deploy'),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Opens the Deploy dialog for a board row, turning pipelines on for the
/// project first when they are off.
Future<void> deployFromBoard(BuildContext context, WidgetRef ref, Project project) async {
  final pipeline = await ensurePipelineProject(ref, project);
  if (pipeline == null || !context.mounted) return;
  await openDeploy(context, ref, pipeline);
  if (context.mounted) ref.invalidate(boardRowProvider(project.id));
}

/// Whether the row offers Sync prod: this machine can deploy and prod is not
/// on the default branch's head yet.
bool _syncable(WidgetRef ref, RepoBoardSnapshot s) {
  if (!ref.watch(capabilitiesProvider).hasLocalDeploy) return false;
  return switch (decideProdSync(s).verdict) {
    ProdSyncVerdict.notSetUp || ProdSyncVerdict.prodNotInRecipe || ProdSyncVerdict.upToDate => false,
    _ => true,
  };
}

/// Sync prod (the primary action: prod to main's newest verified commit)
/// and the full Deploy dialog for anything else.
class _SyncActions extends ConsumerWidget {
  const _SyncActions({required this.id, required this.project, required this.decision});

  final String id;
  final Project project;
  final ProdSyncDecision decision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocked = !decision.canSync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: decision.summary,
          child: FilledButton(
            key: Key('board.row.$id.syncProd'),
            style: FilledButton.styleFrom(
              backgroundColor: blocked ? AppColors.borderStrong : AppColors.accent,
              foregroundColor: blocked ? AppColors.textMuted : AppColors.onAccent,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 30),
              textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            onPressed: () => syncProd(context, ref, project),
            child: const Text('Sync prod', maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
          ),
        ),
        const SizedBox(height: 2),
        TextButton(
          key: Key('board.row.$id.deploy'),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            minimumSize: const Size(0, 22),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: AppColors.textMuted,
            textStyle: const TextStyle(fontSize: 11.5),
          ),
          onPressed: () => deployFromBoard(context, ref, project),
          child: const Text('Deploy…'),
        ),
      ],
    );
  }
}

/// Every environment runs the default branch's newest commit: nothing to
/// deploy, though the same commit can go out again (after an .env change).
class _UpToDate extends StatelessWidget {
  const _UpToDate({required this.id, required this.onRedeploy});

  final String id;
  final VoidCallback onRedeploy;

  @override
  Widget build(BuildContext context) {
    final (_, green) = ciLook(CiState.passed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'The newest commit on the default branch is deployed everywhere this repo deploys to',
          child: Row(
            key: Key('board.row.$id.upToDate'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle, size: 15, color: green.dot),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Up to date',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: green.fg),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        TextButton(
          key: Key('board.row.$id.redeploy'),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            minimumSize: const Size(0, 22),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: AppColors.textMuted,
            textStyle: const TextStyle(fontSize: 11.5),
          ),
          onPressed: onRedeploy,
          child: const Text('Redeploy'),
        ),
      ],
    );
  }
}

/// A row's action while a deploy runs: View deploy, how long it has run,
/// and Cancel.
class _Deploying extends ConsumerWidget {
  const _Deploying({required this.id, required this.name, required this.deploy});

  final String id;
  final String name;
  final ActiveDeploy deploy;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Tooltip(
        message: deploy.isLocal
            ? 'Open its Terminal tab'
            : deploy.actionsRunId != null
            ? 'Open the GitHub Actions run'
            : "Open GitHub's log",
        child: OutlinedButton(
          key: Key('board.row.$id.view'),
          onPressed: () => ref.read(runningDeploysProvider.notifier).view(context, deploy),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_circle_outline, size: 15, color: AppColors.textStrong),
              SizedBox(width: 8),
              Flexible(child: Text('View deploy', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      ),
      const SizedBox(height: 2),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ElapsedText(
              deploy.startedAt,
              key: Key('board.row.$id.elapsed'),
              prefix: '${deploy.environment.name} · ',
              style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
            ),
          ),
          if (deploy.canCancel)
            TextButton(
              key: Key('board.row.$id.cancel'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AppColors.dangerText,
                textStyle: const TextStyle(fontSize: 11),
              ),
              onPressed: () => confirmCancelDeploy(context, ref, deploy, name),
              child: const Text('Cancel'),
            ),
        ],
      ),
    ],
  );
}

/// What an environment runs: version, state and where it ran. While a
/// deploy to it runs: the commit going out and for how long; a click opens it.
class _EnvCell extends ConsumerWidget {
  const _EnvCell({
    super.key,
    required this.version,
    this.behind = false,
    this.behindMain,
    this.active,
    this.tags = const {},
    this.notUsed = false,
  });

  final EnvVersion? version;
  final bool behind;

  /// Commits the default branch is ahead of this environment (prod only).
  final int? behindMain;
  final ActiveDeploy? active;
  final Map<String, String> tags;

  /// The recipe doesn't deploy here (and nothing ever did).
  final bool notUsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (notUsed && active == null) {
      return const Tooltip(
        message: "This repo's .workpulse/deploy.yml doesn't deploy to this environment",
        child: Text('not used', style: TextStyle(fontSize: 12, color: AppColors.textFaint)),
      );
    }
    if (active case final a?) {
      final sha = a.sha ?? version?.sha ?? '';
      final (_, colors) = deploymentLook(DeploymentState.inProgress);
      return InkWell(
        key: Key('${(key! as ValueKey<String>).value}.deploying'),
        borderRadius: BorderRadius.circular(6),
        onTap: () => ref.read(runningDeploysProvider.notifier).view(context, a),
        child: Tooltip(
          message: a.isLocal ? 'Deploying from this machine: open its Terminal tab' : 'Deploying: open it',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _Version(
                tags[sha] ?? (sha.length > 7 ? sha.substring(0, 7) : (sha.isEmpty ? '…' : sha)),
                colors: colors,
              ),
              const SizedBox(height: 3),
              ElapsedText(
                a.startedAt,
                prefix: 'deploying · ',
                style: TextStyle(fontSize: 11, color: colors.fg, decoration: TextDecoration.underline),
              ),
            ],
          ),
        ),
      );
    }
    final v = version;
    if (v == null) return const Text('—', style: TextStyle(color: AppColors.textFaint));
    final (label, colors) = deploymentLook(v.state);
    return Tooltip(
      message: '$label · ${v.sha.length > 7 ? v.sha.substring(0, 7) : v.sha} · ${formatRelative(v.at)}',
      child: _Version(
        v.label,
        colors: colors,
        note: (behindMain ?? 0) > 0
            ? '$behindMain behind main'
            : behind
            ? 'behind'
            : (v.state == DeploymentState.success ? null : label.toLowerCase()),
        noteColors: behind || (behindMain ?? 0) > 0 ? publishLook(PublishState.inReview) : null,
      ),
    );
  }
}

/// A version in mono with a status dot and an optional small pill.
class _Version extends StatelessWidget {
  const _Version(this.text, {this.colors, this.note, this.noteColors});

  final String text;
  final PillColors? colors;
  final String? note;
  final PillColors? noteColors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final n = noteColors ?? c;
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (c != null) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: c.dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
        ],
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.mono.copyWith(fontSize: 12.5, color: AppColors.text),
          ),
        ),
      ],
    );
    final note = this.note;
    if (note == null || n == null) return line;
    // Under the version, so a narrow column never cuts the version off.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        line,
        Padding(
          padding: EdgeInsets.only(left: c == null ? 0 : 14, top: 1),
          child: Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: n.fg),
          ),
        ),
      ],
    );
  }
}

/// Image, package or store statuses stacked in one cell.
class _PublishList extends ConsumerWidget {
  const _PublishList({super.key, required this.statuses});

  final List<PublishStatus> statuses;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (statuses.isEmpty) return const Text('—', style: TextStyle(color: AppColors.textFaint));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final p in statuses)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Tooltip(
              message: [p.target.label, ?p.detail].join(' · '),
              child: InkWell(
                onTap: p.url == null ? null : () => ref.read(linkOpenerProvider).open(p.url!),
                child: switch (p.state) {
                  PublishState.needsCredential => Text(
                    '${_short(p.target)} · Connect…',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFF2C86B)),
                  ),
                  PublishState.error => Text(
                    "${_short(p.target)} · couldn't read",
                    style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                  ),
                  PublishState.missing => Text(
                    '${_short(p.target)} · none',
                    style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                  ),
                  _ => _Version(
                    '${_short(p.target)} ${p.version ?? ''}'.trim(),
                    colors: publishLook(p.state),
                    note: p.detail,
                  ),
                },
              ),
            ),
          ),
      ],
    );
  }

  static String _short(PublishTarget t) => switch (t.kind) {
    PublishKind.docker => (t.image ?? '').startsWith('ghcr.io') ? 'ghcr' : 'docker',
    PublishKind.play => 'Play',
    PublishKind.appstore => 'iOS',
    PublishKind.npm => 'npm',
    PublishKind.pub => 'pub',
    PublishKind.pypi => 'PyPI',
    PublishKind.githubRelease => 'release',
  };
}
