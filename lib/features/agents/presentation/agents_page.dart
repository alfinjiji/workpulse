import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/atoms.dart';
import '../../settings/presentation/settings_page.dart' show SettingsTab, settingsTabProvider;
import 'agents_controller.dart';
import 'run_drawer.dart';

enum AgentsTab {
  team('Team'),
  queue('Queue'),
  lessons('Lessons'),
  ledger('Token ledger');

  const AgentsTab(this.label);
  final String label;
}

class AgentsTabController extends Notifier<AgentsTab> {
  @override
  AgentsTab build() => AgentsTab.team;

  void select(AgentsTab t) => state = t;
}

final agentsTabProvider = NotifierProvider<AgentsTabController, AgentsTab>(AgentsTabController.new);

/// The agent team (#93): who is doing what, the queue, lessons and tokens.
class AgentsPage extends ConsumerWidget {
  const AgentsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(agentsTabProvider);
    final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
    final lessons = ref.watch(lessonsProvider).value ?? const <Lesson>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Header(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
            children: [
              _Stats(runs: runs, lessons: lessons),
              const SizedBox(height: 18),
              switch (tab) {
                AgentsTab.team => _Team(runs: runs, lessons: lessons),
                AgentsTab.queue => _Panel(
                  title: 'Queue',
                  child: _QueueList(runs: runs),
                ),
                AgentsTab.lessons => _Panel(
                  title: 'Lessons · ${lessons.length}',
                  child: _LessonList(lessons),
                ),
                AgentsTab.ledger => _Ledger(runs: runs),
              },
            ],
          ),
        ),
      ],
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(agentsTabProvider);
    final cli = ref.watch(cliInfoProvider).value;
    final local = ref.watch(localModelAvailableProvider).value ?? false;
    final connected = cli?.isOk ?? false;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('Agents', style: AppText.pageTitle),
              const SizedBox(width: 10),
              const TagChip('beta'),
              const Spacer(),
              _Connection(
                ok: connected,
                label: connected ? 'Claude Code connected' : 'Claude Code not found',
              ),
              const SizedBox(width: 14),
              _Connection(ok: local, label: local ? 'Local model ready' : 'No local model'),
              const SizedBox(width: 14),
              FilledButton.icon(
                key: const Key('agents.newRequirement'),
                onPressed: () => context.go(AppRoute.requirement.path),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New requirement'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final t in AgentsTab.values) ...[
                Semantics(
                  selected: t == tab,
                  button: true,
                  child: InkWell(
                    key: Key('agents.tab.${t.name}'),
                    onTap: () => ref.read(agentsTabProvider.notifier).select(t),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: t == tab ? AppColors.accent : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        t.label,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: t == tab ? AppColors.textStrong : AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 22),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _Connection extends StatelessWidget {
  const _Connection({required this.ok, required this.label});
  final bool ok;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: ok ? AppColors.success : AppColors.idle, shape: BoxShape.circle),
      ),
      const SizedBox(width: 7),
      Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
    ],
  );
}

/// Four numbers across the top.
class _Stats extends ConsumerWidget {
  const _Stats({required this.runs, required this.lessons});
  final List<AgentRun> runs;
  final List<Lesson> lessons;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final today = runs.fold<int>(0, (s, r) => s + r.usage.weighted);
    final cap = settings.agentSettingsFor(ref.watch(selectedProjectProvider)).budget.perDay;
    final prs = runs.where((r) => r.prNumber != null).length;
    final repeats = lessons.where((l) => l.hits > 1).length;
    final tiles = [
      ('Cloud tokens today', formatTokens(today), 'of ${formatTokens(cap)} daily cap'),
      ('Lessons learned', '${lessons.length}', '${lessons.where((l) => l.projectId == null).length} global'),
      ('PRs open', '$prs', 'waiting for review or merge'),
      ('Repeat mistakes', '$repeats', 'lessons hit more than once'),
    ];
    return Row(
      children: [
        for (final (i, t) in tiles.indexed) ...[
          if (i > 0) const SizedBox(width: 14),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              decoration: BoxDecoration(
                color: AppColors.column,
                borderRadius: BorderRadius.circular(AppRadii.xl),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.$1, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                  const SizedBox(height: 4),
                  Text(t.$2, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(t.$3, style: const TextStyle(fontSize: 12, color: AppColors.textFaint)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
    decoration: BoxDecoration(
      color: AppColors.column,
      borderRadius: BorderRadius.circular(AppRadii.xl),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

/// Each role's most urgent run: waiting, blocked, running, then the rest.
AgentRun? _runOf(AgentRole role, List<AgentRun> runs) {
  int rank(AgentRun r) => switch (r.status) {
    AgentRunStatus.waiting => 0,
    AgentRunStatus.blocked => 1,
    AgentRunStatus.running => 2,
    _ => 3,
  };
  final mine = runs.where((r) => activeRoleOf(r) == role.id).toList()
    ..sort((a, b) => rank(a).compareTo(rank(b)));
  return mine.firstOrNull;
}

int _urgency(AgentState s) => switch (s) {
  AgentState.waiting => 0,
  AgentState.blocked => 1,
  AgentState.thinking || AgentState.working => 2,
  AgentState.done => 3,
  AgentState.idle => 4,
};

class _Team extends ConsumerWidget {
  const _Team({required this.runs, required this.lessons});
  final List<AgentRun> runs;
  final List<Lesson> lessons;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roles = ref.watch(agentRolesProvider);
    final team = [for (final r in roles) (r, _runOf(r, runs))]
      ..sort((a, b) => _urgency(agentStateOf(a.$2)).compareTo(_urgency(agentStateOf(b.$2))));
    final states = [for (final t in team) agentStateOf(t.$2)];
    final needYou = states.where((s) => s == AgentState.waiting || s == AgentState.blocked).length;
    final working = states.where((s) => s == AgentState.working || s == AgentState.thinking).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Team · ${roles.length} agents',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 12),
            Text(
              '$needYou need you · $working working · ${roles.length - needYou - working} available',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            const gap = 14.0;
            final cols = c.maxWidth >= 1000 ? 4 : (c.maxWidth >= 680 ? 3 : 2);
            final w = (c.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (role, run) in team)
                  SizedBox(
                    width: w,
                    child: _AgentCard(role: role, run: run),
                  ),
                SizedBox(width: w, child: const _CustomRoleCard()),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Panel(
                title: 'Queue',
                trailing: Text(
                  '${ref.watch(appSettingsProvider).agentConcurrency} coding slot',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                child: _QueueList(runs: runs, limit: 4),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _Panel(
                title: 'Recent lessons',
                trailing: TextButton(
                  key: const Key('agents.allLessons'),
                  onPressed: () => ref.read(agentsTabProvider.notifier).select(AgentsTab.lessons),
                  child: const Text('See all'),
                ),
                child: _LessonList(lessons, limit: 3, compact: true),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AgentCard extends ConsumerWidget {
  const _AgentCard({required this.role, required this.run});
  final AgentRole role;
  final AgentRun? run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = this.run;
    final model = ref.watch(appSettingsProvider).modelFor(role);
    final state = agentStateOf(run);
    final attention = state == AgentState.waiting || state == AgentState.blocked;
    return Container(
      key: Key('agentCard.${role.id}'),
      height: 184,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: state == AgentState.waiting
              ? AgentColors.waiting.withValues(alpha: .5)
              : state == AgentState.blocked
              ? AppColors.dangerBorder
              : AppColors.borderStrong,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AgentAvatar(role: role, size: 44, state: state),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      role.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      model == ModelTier.local
                          ? 'Local model'
                          : model.name[0].toUpperCase() + model.name.substring(1),
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (run == null)
            const Text('Available', style: TextStyle(fontSize: 13, color: AppColors.textFaint))
          else ...[
            Text(
              '${run.issueNumber == null ? '' : '#${run.issueNumber} '}${run.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppColors.textBody),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(child: RunStatusPill(run)),
                const SizedBox(width: 8),
                Text(
                  formatTokens(run.usage.weighted),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ],
          const Spacer(),
          if (run != null)
            Align(
              alignment: Alignment.centerRight,
              child: attention
                  ? FilledButton(
                      key: Key('agentCard.${role.id}.action'),
                      style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => showRunDrawer(context, run.id),
                      child: Text(state == AgentState.blocked ? 'See why' : 'Review'),
                    )
                  : TextButton(
                      key: Key('agentCard.${role.id}.action'),
                      onPressed: () => showRunDrawer(context, run.id),
                      child: const Text('Open'),
                    ),
            ),
        ],
      ),
    );
  }
}

class _CustomRoleCard extends ConsumerWidget {
  const _CustomRoleCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) => InkWell(
    key: const Key('agents.customRole'),
    borderRadius: BorderRadius.circular(AppRadii.xl),
    onTap: () {
      ref.read(settingsTabProvider.notifier).select(SettingsTab.agents);
      context.go(AppRoute.settings.path);
    },
    child: Container(
      height: 184,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: AppColors.borderInput),
      ),
      alignment: Alignment.center,
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.add, size: 22, color: AppColors.textMuted),
          SizedBox(height: 8),
          Text('Custom role', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          SizedBox(height: 2),
          Text('Name, prompt, tools, model', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    ),
  );
}

class _QueueList extends ConsumerWidget {
  const _QueueList({required this.runs, this.limit});
  final List<AgentRun> runs;
  final int? limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roles = ref.watch(agentRolesProvider);
    int rank(AgentRun r) => switch (r.status) {
      AgentRunStatus.running => 0,
      AgentRunStatus.waiting => 1,
      AgentRunStatus.blocked => 2,
      AgentRunStatus.queued => 3,
      _ => 4,
    };
    final sorted = [...runs]..sort((a, b) => rank(a).compareTo(rank(b)));
    final shown = limit == null ? sorted : sorted.take(limit!).toList();
    if (shown.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('Nothing queued.', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
      );
    }
    return Column(
      children: [
        for (final (i, r) in shown.indexed)
          InkWell(
            key: Key('queue.${r.id}'),
            onTap: () => showRunDrawer(context, r.id),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                children: [
                  AgentAvatar(role: roleOrCustom(activeRoleOf(r), roles), size: 28, state: agentStateOf(r)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                        Text(
                          [
                            if (r.issueNumber != null) '#${r.issueNumber}',
                            r.projectId,
                            '${formatTokens(r.usage.weighted)} tokens',
                          ].join(' · '),
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  RunStatusPill(r),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _LessonList extends ConsumerWidget {
  const _LessonList(this.lessons, {this.limit, this.compact = false});
  final List<Lesson> lessons;
  final int? limit;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roles = ref.watch(agentRolesProvider);
    final sorted = [...lessons]
      ..sort((a, b) {
        final pin = (b.status == LessonStatus.pinned ? 1 : 0) - (a.status == LessonStatus.pinned ? 1 : 0);
        return pin != 0 ? pin : (b.lastUsedAt ?? b.createdAt).compareTo(a.lastUsedAt ?? a.createdAt);
      });
    final shown = [
      for (final l in limit == null ? sorted : sorted.take(limit!))
        if (l.status != LessonStatus.archived || !compact) l,
    ];
    final store = ref.read(lessonStoreProvider);
    return Column(
      children: [
        for (final (i, l) in shown.indexed)
          Container(
            key: Key('lesson.${l.id}'),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Opacity(
              opacity: l.status == LessonStatus.archived ? .5 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.rule, style: const TextStyle(fontSize: 13, height: 1.35)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            l.roleId == null ? 'All roles' : roleOrCustom(l.roleId!, roles).name,
                            l.projectId ?? 'global',
                            if (l.status == LessonStatus.pinned) 'pinned',
                            if (l.status == LessonStatus.archived) 'archived',
                            l.evidence,
                            'used ${l.hits}×',
                          ].join(' · '),
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ),
                      if (!compact) ...[
                        TextButton(
                          key: Key('lesson.${l.id}.edit'),
                          onPressed: () => _edit(context, store, l),
                          child: const Text('Edit'),
                        ),
                        TextButton(
                          key: Key('lesson.${l.id}.pin'),
                          onPressed: () => unawaited(
                            store.setStatus(
                              l.id,
                              l.status == LessonStatus.pinned ? LessonStatus.active : LessonStatus.pinned,
                            ),
                          ),
                          child: Text(l.status == LessonStatus.pinned ? 'Unpin' : 'Pin'),
                        ),
                        TextButton(
                          key: Key('lesson.${l.id}.archive'),
                          onPressed: () => unawaited(
                            store.setStatus(
                              l.id,
                              l.status == LessonStatus.archived ? LessonStatus.active : LessonStatus.archived,
                            ),
                          ),
                          child: Text(l.status == LessonStatus.archived ? 'Restore' : 'Archive'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No lessons yet. Agents learn one each time a check, review or you catch a mistake.',
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, LessonStore store, Lesson lesson) async {
    final controller = TextEditingController(text: lesson.rule);
    final rule = await showDialog<String>(
      context: context,
      builder: (context) => AppDialog(
        title: 'Edit lesson',
        width: 520,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('lesson.editField'),
              controller: controller,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
            ),
            const SizedBox(height: 8),
            const Text(
              'At most $kMaxLessonWords words. Edited lessons are never rewritten automatically.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('lesson.save'),
              onPressed: () => Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (rule != null && rule.isNotEmpty) await store.edit(lesson.id, rule);
  }
}

/// Tokens per task against its cap.
class _Ledger extends ConsumerWidget {
  const _Ledger({required this.runs});
  final List<AgentRun> runs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final total = runs.fold<int>(0, (s, r) => s + r.usage.weighted);
    final sorted = [...runs]..sort((a, b) => b.usage.weighted.compareTo(a.usage.weighted));
    return _Panel(
      title: 'By task · ${formatTokens(total)} tokens',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in sorted)
            Padding(
              key: Key('ledger.${r.id}'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 300,
                    child: Text(
                      '${r.issueNumber == null ? '' : '#${r.issueNumber} '}${r.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: taskFraction(
                          r,
                          settings.agentSettingsFor(r.projectId).budget,
                        ).clamp(0, 1).toDouble(),
                        minHeight: 6,
                        backgroundColor: AppColors.navActive,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 150,
                    child: Text(
                      '${formatTokens(r.usage.weighted)} of ${formatTokens(taskCap(r, settings.agentSettingsFor(r.projectId).budget))}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          const Text(
            'Cache reads count 10%. Triage and lessons run on the local model and use no cloud tokens.',
            style: TextStyle(fontSize: 12, color: AppColors.textFaint),
          ),
        ],
      ),
    );
  }
}
