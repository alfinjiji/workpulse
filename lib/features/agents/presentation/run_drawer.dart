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
import '../../board/presentation/board_controller.dart';
import 'agents_controller.dart';
import 'board_agent_widgets.dart';

/// Opens [runId]'s drawer from the right edge.
Future<void> showRunDrawer(BuildContext context, String runId) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close',
  barrierColor: const Color(0x66000000),
  transitionDuration: const Duration(milliseconds: 180),
  pageBuilder: (_, _, _) => Align(
    alignment: Alignment.centerRight,
    child: RunDrawer(runId: runId),
  ),
  transitionBuilder: (_, anim, _, child) => SlideTransition(
    position: Tween(begin: const Offset(.3, 0), end: Offset.zero).animate(anim),
    child: FadeTransition(opacity: anim, child: child),
  ),
);

/// The lessons a step of [run] would be given.
final runLessonsProvider = FutureProvider.family<List<Lesson>, String>((ref, runId) async {
  final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
  final run = runs.where((r) => r.id == runId).firstOrNull;
  if (run == null) return const [];
  return ref
      .watch(lessonStoreProvider)
      .relevant(
        LessonQuery(projectId: run.projectId, roleId: run.roleId, terms: lessonTerms(run.title).toList()),
      );
});

/// One task's run: status, budget, timeline, plan, lessons and the gate.
class RunDrawer extends ConsumerWidget {
  const RunDrawer({super.key, required this.runId});

  final String runId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
    final run = runs.where((r) => r.id == runId).firstOrNull;
    final roles = ref.watch(agentRolesProvider);
    return Material(
      key: const Key('runDrawer'),
      color: AppColors.surface,
      child: Container(
        width: 460,
        height: double.infinity,
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: AppColors.borderStrong)),
        ),
        child: run == null
            ? const Center(
                child: Text('This task has finished.', style: TextStyle(color: AppColors.textMuted)),
              )
            : _body(context, ref, run, roles),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, AgentRun run, List<AgentRole> roles) {
    final settings = ref.watch(appSettingsProvider);
    final budget = settings.agentSettingsFor(run.projectId).budget;
    final role = roleOrCustom(activeRoleOf(run), roles);
    final plan = run.handoffs[HandoffKind.plan];
    final lessons = ref.watch(runLessonsProvider(run.id)).value ?? const <Lesson>[];
    final log = ref.watch(agentRunLogProvider(run.id)).value ?? const <RunLogLine>[];
    final unassigned = run.status == AgentRunStatus.unassigned;
    final card = unassigned
        ? ref
              .watch(boardProvider(run.projectId))
              .value
              ?.items
              .where((i) => i.id == run.itemId || i.number == run.issueNumber)
              .firstOrNull
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AgentAvatar(role: role, size: 40, state: agentStateOf(run)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      run.title,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.3),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (run.issueNumber != null) '#${run.issueNumber}',
                        role.name,
                        if (run.size != null) 'size ${run.size!.label}',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 8),
                    RunStatusPill(run),
                  ],
                ),
              ),
              IconButton(
                key: const Key('runDrawer.close'),
                tooltip: 'Close',
                iconSize: 18,
                color: AppColors.textMuted,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            children: [
              if (run.status == AgentRunStatus.blocked && run.blockedReason != null) ...[
                _Notice(text: run.blockedReason!, failures: run.failures),
                const SizedBox(height: 16),
              ],
              if (unassigned) ...[
                const Text(
                  'Nobody is working on this yet. Assign an agent to start planning.',
                  style: TextStyle(fontSize: 13, color: AppColors.textBody),
                ),
                const SizedBox(height: 16),
              ],
              _BudgetMeter(run: run, budget: budget),
              const SizedBox(height: 18),
              const _Heading('Steps'),
              _Timeline(run: run, roles: roles),
              if (log.isNotEmpty) ...[
                const SizedBox(height: 18),
                const _Heading('Live output'),
                _LiveLog(lines: log),
              ],
              if (plan != null) ...[
                const SizedBox(height: 18),
                const _Heading('Plan'),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.input,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: AppColors.borderStrong),
                  ),
                  child: SelectableText(plan, style: const TextStyle(fontSize: 13, height: 1.45)),
                ),
              ],
              if (lessons.isNotEmpty) ...[
                const SizedBox(height: 18),
                _Heading('Lessons given to the agent · ${lessons.length}'),
                for (final l in lessons)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          l.status == LessonStatus.pinned ? Icons.push_pin : Icons.lightbulb_outline,
                          size: 14,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(l.rule, style: const TextStyle(fontSize: 13, height: 1.35))),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton.icon(
                key: const Key('runDrawer.openThread'),
                onPressed: () {
                  final threads = ref.read(agentThreadsProvider).value ?? const <AgentThread>[];
                  ref.read(selectedThreadProvider.notifier).select(threadForRun(threads, run.id)?.id);
                  Navigator.of(context).maybePop();
                  context.go(AppRoute.chats.path);
                },
                icon: const Icon(Icons.forum_outlined, size: 16),
                label: const Text('Open chat thread'),
              ),
              if (card != null)
                AssignAgentButton(projectId: run.projectId, item: card, child: const _AssignLabel()),
              if (run.status == AgentRunStatus.waiting && run.gate != null) ...[
                OutlinedButton(
                  key: const Key('runDrawer.reject'),
                  onPressed: () => rejectWithReason(context, ref, run),
                  child: Text(run.gate == Gate.budget ? 'Stop task' : 'Request changes'),
                ),
                FilledButton(
                  key: const Key('runDrawer.approve'),
                  onPressed: () => unawaited(ref.read(agentActionsProvider).approve(run)),
                  child: Text(
                    run.gate == Gate.budget
                        ? 'Add ${formatTokens(kBudgetTopUp)} tokens'
                        : gateAction(run.gate!),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Asks why, then rejects [run]'s gate (the budget gate stops the task).
Future<void> rejectWithReason(BuildContext context, WidgetRef ref, AgentRun run) async {
  if (run.gate == Gate.budget) {
    await ref.read(agentActionsProvider).reject(run, 'Stopped at the token budget');
    return;
  }
  final controller = TextEditingController();
  final reason = await showDialog<String>(
    context: context,
    builder: (context) => AppDialog(
      title: 'Request changes',
      width: 480,
      body: TextField(
        key: const Key('reject.reason'),
        controller: controller,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(hintText: 'What should change? The agent gets this as feedback.'),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('reject.send'),
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Send to agent'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  if (reason == null || reason.isEmpty) return;
  await ref.read(agentActionsProvider).reject(run, reason);
}

/// Looks like the drawer's filled buttons; the menu around it takes the tap.
class _AssignLabel extends StatelessWidget {
  const _AssignLabel();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
    decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(AppRadii.md)),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.smart_toy_outlined, size: 16, color: Colors.white),
        SizedBox(width: 8),
        Text(
          'Assign agent',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
        ),
      ],
    ),
  );
}

/// The newest lines a run streamed: tool calls, text, errors.
class _LiveLog extends StatelessWidget {
  const _LiveLog({required this.lines});
  final List<RunLogLine> lines;

  static const _shown = 12;

  @override
  Widget build(BuildContext context) {
    final shown = lines.length > _shown ? lines.sublist(lines.length - _shown) : lines;
    return Container(
      key: const Key('runDrawer.log'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.input,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in shown)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      switch (l.kind) {
                        RunLogKind.tool => Icons.build_outlined,
                        RunLogKind.error => Icons.error_outline,
                        RunLogKind.info => Icons.info_outline,
                        RunLogKind.text => Icons.notes,
                      },
                      size: 13,
                      color: l.kind == RunLogKind.error ? AgentColors.blockedText : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        fontFamily: l.kind == RunLogKind.tool ? AppFonts.mono : null,
                        color: l.kind == RunLogKind.text ? AppColors.text : AppColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.failures});
  final String text;
  final List<String> failures;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AgentColors.blockedBg,
      borderRadius: BorderRadius.circular(AppRadii.md),
      border: Border.all(color: AppColors.dangerBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AgentColors.blockedText),
        ),
        for (final f in failures.take(5)) ...[
          const SizedBox(height: 6),
          Text(f, style: AppText.mono.copyWith(color: AppColors.textBody)),
        ],
      ],
    ),
  );
}

class _BudgetMeter extends StatelessWidget {
  const _BudgetMeter({required this.run, required this.budget});
  final AgentRun run;
  final TokenBudget budget;

  @override
  Widget build(BuildContext context) {
    final fraction = taskFraction(run, budget);
    final color = fraction >= 1
        ? AgentColors.blocked
        : fraction >= .8
        ? AgentColors.waiting
        : AppColors.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Token budget', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(
              '${formatTokens(run.usage.weighted)} of ${formatTokens(taskCap(run, budget))}',
              key: const Key('runDrawer.budget'),
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: fraction.clamp(0, 1).toDouble(),
            minHeight: 6,
            color: color,
            backgroundColor: AppColors.navActive,
          ),
        ),
        const SizedBox(height: 6),
        const Text('Cache reads count 10%.', style: TextStyle(fontSize: 11, color: AppColors.textFaint)),
      ],
    );
  }
}

/// The run's steps: done, current (with the gate or status) and still to come.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.run, required this.roles});
  final AgentRun run;
  final List<AgentRole> roles;

  @override
  Widget build(BuildContext context) {
    final steps = [
      for (final s in WorkflowStep.values)
        if (s != WorkflowStep.done && (s != WorkflowStep.design || run.isUi)) s,
    ];
    return Column(
      children: [
        for (final s in steps)
          Builder(
            builder: (context) {
              final done = s.index < run.step.index || run.step == WorkflowStep.done;
              final current = s == run.step;
              final probe = run.copyWith(step: s);
              // Until a coder is chosen, the coder's steps belong to nobody.
              final noCoder =
                  run.step.index <= WorkflowStep.triage.index &&
                  (s == WorkflowStep.code || s == WorkflowStep.prOpen);
              final roleId = noCoder ? 'Not assigned yet' : kEngine.planFor(probe).roleId ?? run.roleId;
              final role = roleOrCustom(roleId, roles);
              final state = done
                  ? AgentState.done
                  : current
                  ? agentStateOf(run)
                  : AgentState.idle;
              return Opacity(
                opacity: done || current ? 1 : .55,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      AgentAvatar(role: role, size: 24, state: state),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          s == WorkflowStep.checks ? 'Checks (no model)' : '${stepLabel(s)} · ${role.name}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: current ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (current)
                        RunStatusPill(run)
                      else
                        Text(
                          done ? 'done' : 'later',
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
