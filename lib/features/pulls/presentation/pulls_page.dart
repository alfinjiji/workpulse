import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/shell/phone_shell.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../../../core/link_opener.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'project_filter.dart';
import 'pulls_controller.dart';

typedef PillLook = ({Color fg, Color bg, Color? dot});

PillLook checksLook(ChecksState s) => switch (s) {
  ChecksState.success => (fg: const Color(0xFF7FE0B0), bg: const Color(0xFF12251D), dot: AppColors.success),
  ChecksState.pending => (fg: const Color(0xFFF2C86B), bg: const Color(0xFF2A2212), dot: AppColors.warning),
  ChecksState.failure => (fg: AppColors.dangerText, bg: const Color(0xFF2A1619), dot: AppColors.danger),
  ChecksState.none => (fg: AppColors.textMuted, bg: const Color(0xFF1A2130), dot: AppColors.idle),
};

(String, PillLook) reviewLook(PullRequest pr) => switch (pr.state) {
  PrState.merged => ('Merged', (fg: const Color(0xFFC4B5FD), bg: const Color(0xFF1F1A33), dot: null)),
  PrState.closed => ('Closed', (fg: AppColors.textMuted, bg: const Color(0xFF1A2130), dot: null)),
  PrState.draft => ('Draft', (fg: AppColors.textSecondary, bg: const Color(0xFF1A2130), dot: null)),
  PrState.open => switch (pr.reviewDecision) {
    ReviewDecision.approved => (
      'Approved',
      (fg: const Color(0xFF7FE0B0), bg: const Color(0xFF12251D), dot: null),
    ),
    ReviewDecision.changesRequested => (
      'Changes requested',
      (fg: AppColors.dangerText, bg: const Color(0xFF2A1619), dot: null),
    ),
    _ => ('Review required', (fg: AppColors.textSecondary, bg: const Color(0xFF1A2130), dot: null)),
  },
};

Color stateDot(PrState s) => switch (s) {
  PrState.open => AppColors.success,
  PrState.draft => AppColors.textFaint,
  PrState.merged => AppColors.purple,
  PrState.closed => AppColors.danger,
};

/// Open PRs across every linked repo, with Project and Status filters.
class PullsPage extends ConsumerWidget {
  const PullsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(pullsViewProvider);
    final controller = ref.read(pullsViewProvider.notifier);
    final all = ref.watch(pullsProvider).value ?? const <PullRequest>[];
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final rows = ref.watch(visiblePullsProvider);
    final selected = rows.where((p) => p.id == view.selected).firstOrNull ?? rows.firstOrNull;

    final statusScoped = all.where((p) => view.status.matches(p.state) && view.matchesQuery(p));
    final projectCounts = {
      for (final p in projects) p.id: statusScoped.where((x) => x.projectId == p.id).length,
    };
    final projectScoped = all.where((p) => view.matchesProject(p) && view.matchesQuery(p));
    final openCount = all.where((p) => PrStatusFilter.open.matches(p.state)).length;
    final openProjects = all
        .where((p) => PrStatusFilter.open.matches(p.state))
        .map((p) => p.projectId)
        .toSet()
        .length;

    if (isPhone(context)) {
      return _PhonePulls(
        rows: rows,
        projects: projects,
        projectCounts: projectCounts,
        statusCounts: {
          for (final s in PrStatusFilter.values) s: projectScoped.where((p) => s.matches(p.state)).length,
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Pull requests', style: AppText.pageTitle),
                  const SizedBox(height: 4),
                  Text(
                    '$openCount open across $openProjects projects',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
              SearchField(hint: 'Search title, #number, branch', width: 280, onChanged: controller.setQuery),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
          child: Wrap(
            spacing: 24,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Project',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                  ),
                  ProjectFilterButton(
                    projects: projects,
                    selected: view.projectIds,
                    counts: projectCounts,
                    onToggle: controller.toggleProject,
                    onAll: controller.allProjects,
                  ),
                  for (final id in view.projectIds)
                    InputChip(
                      key: Key('pulls.chip.$id'),
                      label: Text(id, style: const TextStyle(fontSize: 12)),
                      backgroundColor: AppColors.accentBg,
                      side: const BorderSide(color: Color(0xFF2B3D66)),
                      deleteIconColor: AppColors.accentSoft,
                      deleteButtonTooltipMessage: 'Remove $id filter',
                      onDeleted: () => controller.toggleProject(id),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              Semantics(
                label: 'Filter by status',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Status',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                    ),
                    for (final s in PrStatusFilter.values)
                      ToggleChip(
                        key: Key('pulls.status.${s.name}'),
                        label: s.label,
                        selected: view.status == s,
                        count: projectScoped.where((p) => s.matches(p.state)).length,
                        onTap: () => controller.setStatus(s),
                      ),
                    if (view.isFiltered)
                      TextButton(onPressed: controller.clear, child: const Text('Clear filters')),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final list = _PullList(rows: rows, selectedId: selected?.id, onSelect: controller.select);
              if (c.maxWidth < 900 || selected == null) return list;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: list),
                  SizedBox(width: 360, child: _PullDetail(pr: selected)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Phone: search, status chips and a list of cards; a card opens its
/// detail full screen (back returns to the list).
class _PhonePulls extends ConsumerStatefulWidget {
  const _PhonePulls({
    required this.rows,
    required this.projects,
    required this.projectCounts,
    required this.statusCounts,
  });

  final List<PullRequest> rows;
  final List<Project> projects;
  final Map<String, int> projectCounts;
  final Map<PrStatusFilter, int> statusCounts;

  @override
  ConsumerState<_PhonePulls> createState() => _PhonePullsState();
}

class _PhonePullsState extends ConsumerState<_PhonePulls> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(pullsViewProvider);
    final controller = ref.read(pullsViewProvider.notifier);
    final open =
        widget.rows.where((p) => p.id == _open).firstOrNull ??
        (ref.watch(pullsProvider).value ?? const <PullRequest>[]).where((p) => p.id == _open).firstOrNull;

    if (open != null) {
      return PhoneBackHandler(
        active: true,
        onBack: () => setState(() => _open = null),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
              child: Row(
                children: [
                  TextButton.icon(
                    key: const Key('pulls.backToList'),
                    onPressed: () => setState(() => _open = null),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('All pull requests'),
                  ),
                ],
              ),
            ),
            Expanded(child: _PullDetail(pr: open, phone: true)),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: SearchField(
                  hint: 'Search PRs',
                  width: double.infinity,
                  onChanged: controller.setQuery,
                ),
              ),
              const SizedBox(width: 8),
              ProjectFilterButton(
                projects: widget.projects,
                selected: view.projectIds,
                counts: widget.projectCounts,
                onToggle: controller.toggleProject,
                onAll: controller.allProjects,
              ),
            ],
          ),
        ),
        PhoneChipBar(
          key: const Key('pulls.statuses'),
          children: [
            for (final s in PrStatusFilter.values)
              PhoneChip(
                key: Key('pulls.status.${s.name}'),
                label: s.label,
                count: widget.statusCounts[s],
                selected: view.status == s,
                onTap: () => controller.setStatus(s),
              ),
          ],
        ),
        Expanded(
          child: widget.rows.isEmpty
              ? PhoneEmpty(
                  icon: Icons.merge_outlined,
                  title: 'No pull requests',
                  text: view.isFiltered ? 'Nothing matches these filters.' : null,
                  action: view.isFiltered
                      ? OutlinedButton(onPressed: controller.clear, child: const Text('Clear filters'))
                      : null,
                )
              : ListView.separated(
                  key: const Key('pulls.list'),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: widget.rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) => _card(widget.rows[i]),
                ),
        ),
      ],
    );
  }

  Widget _card(PullRequest pr) {
    final checks = checksLook(pr.checks);
    final (reviewText, review) = reviewLook(pr);
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        side: const BorderSide(color: AppColors.borderStrong),
      ),
      child: InkWell(
        key: Key('pr.${pr.id}'),
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
        onTap: () {
          ref.read(pullsViewProvider.notifier).select(pr.id);
          setState(() => _open = pr.id);
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: stateDot(pr.state), shape: BoxShape.circle),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      pr.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 18),
                child: Text(
                  pr.branchSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono.copyWith(color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 18),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ProjectSwatch(pr.projectId, size: 8),
                        const SizedBox(width: 6),
                        Text(
                          pr.projectId,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                    StatusPill(label: pr.checksSummary, fg: checks.fg, bg: checks.bg, dot: checks.dot),
                    StatusPill(label: reviewText, fg: review.fg, bg: review.bg),
                    Text(
                      formatRelative(pr.updatedAt),
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PullList extends StatelessWidget {
  const _PullList({required this.rows, required this.selectedId, required this.onSelect});

  final List<PullRequest> rows;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  static const _flex = [5, 2, 2, 3, 1];

  @override
  Widget build(BuildContext context) {
    Widget header(String t, int f) => Expanded(
      flex: f,
      child: Text(
        t.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: .6,
          color: AppColors.textFaint,
        ),
      ),
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(24, 0, 16, 20),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                header('Pull request', _flex[0]),
                header('Project', _flex[1]),
                header('Checks', _flex[2]),
                header('Review / state', _flex[3]),
                header('Updated', _flex[4]),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Text(
                      'No pull requests match these filters.',
                      style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                    ),
                  )
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (context, i) => _row(rows[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(PullRequest pr) {
    final checks = checksLook(pr.checks);
    final (reviewText, review) = reviewLook(pr);
    final selected = pr.id == selectedId;
    return Material(
      color: selected ? AppColors.navActive : Colors.transparent,
      child: InkWell(
        key: Key('pr.${pr.id}'),
        onTap: () => onSelect(pr.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                flex: _flex[0],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: stateDot(pr.state), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            pr.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Text(
                        pr.branchSummary,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.mono.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: _flex[1],
                child: Row(
                  children: [
                    ProjectSwatch(pr.projectId, size: 8),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        pr.projectId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: _flex[2],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(label: pr.checksSummary, fg: checks.fg, bg: checks.bg, dot: checks.dot),
                ),
              ),
              Expanded(
                flex: _flex[3],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(label: reviewText, fg: review.fg, bg: review.bg),
                ),
              ),
              Expanded(
                flex: _flex[4],
                child: Text(
                  formatRelative(pr.updatedAt),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "21s", "1m 05s", "2h 03m". GitHub sometimes reports a finish a moment
/// before the start (skipped jobs): never show a negative time.
String formatCheckDuration(Duration d) => formatElapsed(d);

/// Fetches the PR branch and switches to it.
String checkoutCommand(String branch) => 'git fetch origin $branch && git switch $branch';

class _PullDetail extends ConsumerWidget {
  const _PullDetail({required this.pr, this.phone = false});

  final PullRequest pr;

  /// Full screen on a phone: no card around it.
  final bool phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.read(linkOpenerProvider);
    final update = ref.watch(branchUpdatesProvider.select((m) => m[pr.id])) ?? const BranchUpdate();
    final status = ref.watch(branchStatusProvider(pr.id)).value;
    final updated = update.updatedHead != null && update.updatedHead == pr.headRefOid;
    final behind = pr.isOpen && !updated && (status?.isBehind ?? false) ? status!.behindBy : 0;
    final outdated = behind > 0 || update.busy;
    final stateLabel = switch (pr.state) {
      PrState.open => 'Open',
      PrState.draft => 'Draft',
      PrState.merged => 'Merged',
      PrState.closed => 'Closed',
    };
    return Container(
      key: const Key('pulls.detail'),
      margin: phone ? EdgeInsets.zero : const EdgeInsets.fromLTRB(0, 0, 24, 20),
      decoration: phone
          ? null
          : BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.borderStrong),
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
      child: ListView(
        padding: phone ? const EdgeInsets.fromLTRB(16, 4, 16, 24) : const EdgeInsets.all(18),
        children: [
          Text(
            '${pr.projectId} · #${pr.number} · $stateLabel',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 6),
          Text(pr.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 6),
          Text(
            [
              if (pr.linkedIssues.isNotEmpty) 'Closes ${pr.linkedIssues.map((n) => '#$n').join(', ')}',
              'by ${pr.author}',
              '+${pr.additions} −${pr.deletions}',
            ].join(' · '),
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          if (outdated) ...[
            const SizedBox(height: 16),
            _OutdatedBanner(pr: pr, behindBy: behind, update: update),
          ],
          const SizedBox(height: 18),
          const Text('CHECKS', style: AppText.overline),
          const SizedBox(height: 8),
          if (pr.checkRuns.isEmpty)
            const Text('No checks have run.', style: TextStyle(fontSize: 13, color: AppColors.textFaint)),
          for (final c in pr.checkRuns)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: checksLook(c.state).dot, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(c.name, style: const TextStyle(fontSize: 13))),
                  Text(switch (c.state) {
                    ChecksState.pending => 'running',
                    ChecksState.none => 'queued',
                    _ => c.duration == null ? '' : formatCheckDuration(c.duration!),
                  }, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ),
          const SizedBox(height: 18),
          if (pr.canMerge) ...[
            FilledButton.icon(
              key: const Key('pulls.merge'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF238636),
                foregroundColor: Colors.white,
              ),
              onPressed: outdated
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => MergePullDialog(pr: pr),
                    ),
              icon: const Icon(Icons.merge, size: 16),
              label: const Text('Merge pull request'),
            ),
            if (outdated) ...[
              const SizedBox(height: 6),
              Text(
                update.busy
                    ? 'Merging is off while the branch updates.'
                    : 'Merging is off until the branch is up to date.',
                key: const Key('pulls.mergeOff'),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
            const SizedBox(height: 8),
          ],
          OutlinedButton(onPressed: () => links.open(pr.htmlUrl), child: const Text('Open on GitHub ↗')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('pulls.copyLink'),
            onPressed: () async {
              await links.copy(pr.htmlUrl.toString());
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('Copied the link to #${pr.number}')));
              }
            },
            icon: const Icon(Icons.link, size: 14),
            label: const Text('Copy link'),
          ),
          const SizedBox(height: 8),
          Tooltip(
            message: checkoutCommand(pr.headRef),
            waitDuration: const Duration(milliseconds: 600),
            child: OutlinedButton.icon(
              key: const Key('pulls.copyCheckout'),
              onPressed: () async {
                await links.copy(checkoutCommand(pr.headRef));
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('Copied the command to check out ${pr.headRef}')));
                }
              },
              icon: const Icon(Icons.content_copy, size: 14),
              label: const Text('Copy checkout command'),
            ),
          ),
        ],
      ),
    );
  }
}

/// "This branch is out of date", with Update branch (merge by default, or
/// rebase from the menu).
class _OutdatedBanner extends ConsumerWidget {
  const _OutdatedBanner({required this.pr, required this.behindBy, required this.update});

  final PullRequest pr;
  final int behindBy;
  final BranchUpdate update;

  Future<void> _run(BuildContext context, WidgetRef ref, BranchUpdateMethod method) async {
    if (method == BranchUpdateMethod.rebase) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
          title: 'Update with rebase?',
          width: 460,
          body: Text(
            'This rewrites ${pr.headRef} on top of ${pr.baseRef}. Anyone who has the branch checked '
            'out must fetch it again.',
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
              const SizedBox(width: 12),
              FilledButton(
                key: const Key('pulls.rebaseConfirm'),
                onPressed: () => Navigator.of(dialog).pop(true),
                child: const Text('Update with rebase'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !context.mounted) return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final failure = await ref.read(branchUpdatesProvider.notifier).update(pr, method);
    if (failure == null) {
      messenger.showSnackBar(SnackBar(content: Text('Updated #${pr.number} from ${pr.baseRef}')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conflicts = pr.mergeable == Mergeable.conflicting;
    const green = Color(0xFF238636);
    return Container(
      key: const Key('pulls.outdated'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.warning.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.warning),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'This branch is out of date',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            update.busy
                ? 'Updating ${pr.headRef}…'
                : '$behindBy ${behindBy == 1 ? 'commit' : 'commits'} behind ${pr.baseRef}',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
          if (conflicts) ...[
            const SizedBox(height: 8),
            Text(
              'It conflicts with ${pr.baseRef}. Resolve the conflicts on GitHub.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('pulls.resolve'),
              onPressed: () => ref.read(linkOpenerProvider).open(pr.htmlUrl),
              child: const Text('Resolve on GitHub ↗'),
            ),
          ] else if (pr.viewerCanUpdateBranch) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  key: const Key('pulls.updateBranch'),
                  style: FilledButton.styleFrom(
                    backgroundColor: green,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 34),
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.horizontal(left: Radius.circular(AppRadii.md)),
                    ),
                  ),
                  onPressed: update.busy ? null : () => _run(context, ref, BranchUpdateMethod.merge),
                  icon: update.busy
                      ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync, size: 15),
                  label: Text(update.busy ? 'Updating…' : 'Update branch'),
                ),
                const SizedBox(width: 1),
                MenuAnchor(
                  // Opens leftwards: the panel sits at the window's edge.
                  alignmentOffset: const Offset(-200, 4),
                  menuChildren: [
                    for (final m in BranchUpdateMethod.values)
                      MenuItemButton(
                        key: Key('pulls.update.${m.name}'),
                        leadingIcon: Icon(
                          Icons.check,
                          size: 15,
                          color: m == BranchUpdateMethod.merge ? AppColors.text : Colors.transparent,
                        ),
                        onPressed: () => _run(context, ref, m),
                        child: Text(m.label),
                      ),
                  ],
                  builder: (context, menu, _) => Semantics(
                    label: 'Choose how to update',
                    child: FilledButton(
                      key: const Key('pulls.updateMenu'),
                      style: FilledButton.styleFrom(
                        backgroundColor: green,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(32, 34),
                        padding: EdgeInsets.zero,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.horizontal(right: Radius.circular(AppRadii.md)),
                        ),
                      ),
                      onPressed: update.busy ? null : () => menu.isOpen ? menu.close() : menu.open(),
                      child: const Icon(Icons.arrow_drop_down, size: 18),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (update.error != null) ...[
            const SizedBox(height: 10),
            Text(
              update.error!,
              key: const Key('pulls.updateError'),
              style: const TextStyle(fontSize: 12.5, color: AppColors.dangerText),
            ),
          ],
        ],
      ),
    );
  }
}

/// Confirms a merge from WorkPulse: the method (as on GitHub), and what
/// GitHub might still block on (failing checks, missing approval).
class MergePullDialog extends ConsumerStatefulWidget {
  const MergePullDialog({super.key, required this.pr});

  final PullRequest pr;

  @override
  ConsumerState<MergePullDialog> createState() => _MergePullDialogState();
}

/// The last method and branch choice per repo, for this app session.
final _lastMethod = <String, MergeMethod>{};
final _lastDelete = <String, bool>{};

class _MergePullDialogState extends ConsumerState<MergePullDialog> {
  late MergeMethod _method;
  late bool _deleteBranch;
  bool _busy = false;
  String? _error;

  PullRequest get pr => widget.pr;
  bool get _canDelete => pr.headRefId != null && !pr.deleteBranchOnMerge;

  @override
  void initState() {
    super.initState();
    final last = _lastMethod[pr.repo.fullName];
    _method = last != null && pr.mergeMethods.contains(last) ? last : pr.mergeMethods.first;
    _deleteBranch = _lastDelete[pr.repo.fullName] ?? false;
  }

  Future<void> _merge() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(pullRepoProvider);
    final r = await repo.merge(pr, _method);
    if (!mounted) return;
    switch (r) {
      case Ok():
        _lastMethod[pr.repo.fullName] = _method;
        if (_canDelete) _lastDelete[pr.repo.fullName] = _deleteBranch;
        var message = 'Merged #${pr.number} into ${pr.baseRef}';
        if (_canDelete && _deleteBranch) {
          final d = await repo.deleteBranch(pr);
          message += switch (d) {
            Ok() => ' and deleted ${pr.headRef}',
            Err(:final error) => ", but couldn't delete ${pr.headRef}: ${error.message}",
          };
        }
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(SnackBar(content: Text(message)));
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocker = pr.mergeBlocker;
    final warnings = [
      if (pr.reviewDecision == ReviewDecision.changesRequested) 'Changes were requested.',
      if (pr.reviewDecision == ReviewDecision.reviewRequired) 'A review is required.',
    ];
    return AppDialog(
      title: 'Merge pull request',
      width: 520,
      subtitle: Text(
        '${pr.repo.fullName} · #${pr.number}',
        style: AppText.mono.copyWith(color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(pr.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            'Merge ${pr.headRef} into ${pr.baseRef}',
            style: AppText.mono.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          const FieldLabel('Method'),
          RadioGroup<MergeMethod>(
            groupValue: _method,
            onChanged: (m) => _busy || m == null ? null : setState(() => _method = m),
            child: Column(
              children: [
                for (final m in pr.mergeMethods)
                  RadioListTile<MergeMethod>(
                    key: Key('merge.method.${m.name}'),
                    value: m,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.label, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ),
          if (_canDelete)
            CheckboxListTile(
              key: const Key('merge.deleteBranch'),
              value: _deleteBranch,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: _busy ? null : (v) => setState(() => _deleteBranch = v ?? false),
              title: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Delete '),
                    TextSpan(text: pr.headRef, style: AppText.mono.copyWith(fontSize: 12.5)),
                    const TextSpan(text: ' after merging'),
                  ],
                ),
                style: const TextStyle(fontSize: 13),
              ),
            )
          else if (pr.deleteBranchOnMerge)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'GitHub deletes the branch after merging (repository setting).',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          if (blocker != null)
            Container(
              key: const Key('merge.blocked'),
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  const Icon(Icons.block, size: 15, color: AppColors.dangerText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(blocker, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
                  ),
                ],
              ),
            ),
          for (final w in warnings)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 15, color: AppColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(w, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ),
                ],
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('merge.error'),
              style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
            ),
          ],
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('merge.confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF238636),
              foregroundColor: Colors.white,
            ),
            onPressed: _busy || blocker != null ? null : _merge,
            child: Text(_busy ? 'Merging…' : 'Confirm merge'),
          ),
        ],
      ),
    );
  }
}
