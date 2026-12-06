import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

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
String formatCheckDuration(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m ${(s % 60).toString().padLeft(2, '0')}s';
  return '${s ~/ 3600}h ${(s % 3600 ~/ 60).toString().padLeft(2, '0')}m';
}

/// Fetches the PR branch and switches to it.
String checkoutCommand(String branch) => 'git fetch origin $branch && git switch $branch';

class _PullDetail extends ConsumerWidget {
  const _PullDetail({required this.pr});

  final PullRequest pr;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.read(linkOpenerProvider);
    final stateLabel = switch (pr.state) {
      PrState.open => 'Open',
      PrState.draft => 'Draft',
      PrState.merged => 'Merged',
      PrState.closed => 'Closed',
    };
    return Container(
      key: const Key('pulls.detail'),
      margin: const EdgeInsets.fromLTRB(0, 0, 24, 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.borderStrong),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: ListView(
        padding: const EdgeInsets.all(18),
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
          FilledButton(onPressed: () => links.open(pr.htmlUrl), child: const Text('Open on GitHub ↗')),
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
