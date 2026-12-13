import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/atoms.dart';
import '../../board/presentation/board_controller.dart';

// Agent state the screens share (#93), and the user's decisions: gates,
// assigning an agent, auto-pick. The run loop itself is #95; here a
// decision moves the run through [WorkflowEngine] and is saved.

const kEngine = WorkflowEngine();

/// Built-in roles (custom roles arrive with #95).
final agentRolesProvider = Provider<List<AgentRole>>((ref) => ref.watch(agentRoleListProvider));

/// [id]'s role, or a grey custom placeholder for an unknown id.
AgentRole roleOrCustom(String id, List<AgentRole> roles) =>
    roleById(id, roles: roles) ??
    AgentRole(
      id: id,
      name: id,
      color: 0xFF95A0B2,
      accessory: AvatarAccessory.dot,
      defaultModel: ModelTier.sonnet,
      allowedTools: const [],
      prompt: '',
      isCustom: true,
    );

/// The role doing [run]'s current step (the coder when no model runs).
String activeRoleOf(AgentRun run) => kEngine.planFor(run).roleId ?? run.roleId;

/// Active run per (project, issue number), for the board's cards.
final agentRunByIssueProvider = Provider.family<AgentRun?, (String, int)>((ref, key) {
  final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
  return runs.where((r) => r.projectId == key.$1 && r.issueNumber == key.$2).firstOrNull;
});

/// The task thread of [runId], if any. A requirement chat also remembers its
/// run, but the agents don't talk there.
AgentThread? threadForRun(List<AgentThread> threads, String runId) =>
    threads.where((t) => t.kind == ThreadKind.task && t.runId == runId).firstOrNull;

/// The chat the Chats screen shows; set before navigating there.
class SelectedThread extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedThreadProvider = NotifierProvider<SelectedThread, String?>(SelectedThread.new);

/// Tokens as `182k` / `1.5M`.
String formatTokens(int n) {
  if (n >= 1000000) {
    final m = n / 1000000;
    return '${m >= 10 || m == m.roundToDouble() ? m.round() : m.toStringAsFixed(1)}M';
  }
  if (n >= 1000) return '${(n / 1000).round()}k';
  return '$n';
}

String stepLabel(WorkflowStep s) => switch (s) {
  WorkflowStep.spec => 'Writing spec',
  WorkflowStep.triage => 'Triage',
  WorkflowStep.plan => 'Planning',
  WorkflowStep.design => 'Designing',
  WorkflowStep.code => 'Coding',
  WorkflowStep.checks => 'Running checks',
  WorkflowStep.qa => 'QA',
  WorkflowStep.review => 'Review',
  WorkflowStep.prOpen => 'Opening PR',
  WorkflowStep.done => 'Done',
};

String gateAction(Gate g) => switch (g) {
  Gate.spec => 'Approve spec',
  Gate.plan => 'Approve plan',
  Gate.merge => 'Approve merge',
  Gate.budget => 'Add budget',
};

/// What [run] is doing, in a few words, and the pill colours for it.
({String label, Color fg, Color bg}) runStatus(AgentRun run) => switch (run.status) {
  AgentRunStatus.waiting => switch (run.gate) {
    Gate.merge => (
      label: 'PR #${run.prNumber} ready to merge',
      fg: AppColors.successText,
      bg: AppColors.successBg,
    ),
    Gate.budget => (label: 'Over token budget', fg: AgentColors.waiting, bg: AgentColors.waitingBg),
    final g => (
      label: g == null ? 'Needs you' : gateAction(g),
      fg: AgentColors.waiting,
      bg: AgentColors.waitingBg,
    ),
  },
  AgentRunStatus.blocked => (label: 'Blocked', fg: AgentColors.blockedText, bg: AgentColors.blockedBg),
  AgentRunStatus.running => (
    label: run.step == WorkflowStep.code
        ? 'Coding · try ${run.attempts + 1} of ${kEngine.maxAttempts}${run.escalated ? ' · Opus' : ''}'
        : stepLabel(run.step),
    fg: AppColors.accentSoft,
    bg: AppColors.accentBg,
  ),
  AgentRunStatus.queued => (
    label: 'Queued · ${stepLabel(run.step)}',
    fg: AppColors.textMuted,
    bg: AppColors.surface,
  ),
  AgentRunStatus.unassigned => (label: 'Needs an agent', fg: AppColors.textMuted, bg: AppColors.surface),
  AgentRunStatus.done => (label: 'Done', fg: AppColors.successText, bg: AppColors.successBg),
  AgentRunStatus.cancelled => (label: 'Cancelled', fg: AppColors.textMuted, bg: AppColors.surface),
};

/// Tokens the user adds at the budget gate.
const kBudgetTopUp = 200000;

class AgentActions {
  AgentActions(this._ref);
  final Ref _ref;

  AgentRunRepo get _runs => _ref.read(agentRunRepoProvider);
  AgentChatRepo get _chat => _ref.read(agentChatRepoProvider);

  /// Feeds [event] to the engine and saves the result; the run loop then
  /// carries out its effects (merge the PR, record a lesson, notify).
  Future<AppResult<AgentRun>> apply(AgentRun run, EngineEvent event, {String? note}) async {
    final settings = _ref.read(appSettingsProvider).agentSettingsFor(run.projectId);
    final t = kEngine.next(run, event, settings, DateTime.now());
    if (identical(t.run, run)) return Ok(run);
    final saved = await _runs.save(t.run);
    if (saved case Err(:final error)) return Err(error);
    final threads = _ref.read(agentThreadsProvider).value ?? const <AgentThread>[];
    if (threadForRun(threads, run.id) case final thread?) {
      if (note != null) {
        await _chat.post(
          AgentMessage(
            id: 'evt-${DateTime.now().microsecondsSinceEpoch}',
            threadId: thread.id,
            from: 'system',
            text: note,
            kind: MessageKind.event,
            createdAt: DateTime.now(),
          ),
        );
      }
      if (t.run.status != AgentRunStatus.waiting) await _chat.markSeen(thread.id);
    }
    await _ref.read(agentLoopProvider).handle(run, t);
    return Ok(t.run);
  }

  Future<AppResult<AgentRun>> approve(AgentRun run) {
    final gate = run.gate;
    if (gate == null) return Future.value(Ok(run));
    return apply(
      run,
      GateApproved(gate, addTokens: gate == Gate.budget ? kBudgetTopUp : 0),
      note: switch (gate) {
        Gate.spec => 'You approved the spec',
        Gate.plan => 'You approved the plan',
        Gate.merge => 'You approved the merge of PR #${run.prNumber}',
        Gate.budget => 'You added ${formatTokens(kBudgetTopUp)} tokens',
      },
    );
  }

  Future<AppResult<AgentRun>> reject(AgentRun run, String reason) {
    final gate = run.gate;
    if (gate == null) return Future.value(Ok(run));
    return apply(
      run,
      GateRejected(gate, reason),
      note: gate == Gate.budget ? 'You stopped the task' : 'You asked for changes: $reason',
    );
  }

  /// Assigns [roleId] to [item] on the board (the `agent:<role>` label,
  /// replacing another agent's) and starts or re-routes its run.
  Future<AppFailure?> assign(String projectId, BoardItem item, String roleId) async {
    final labels = [
      for (final l in item.labels)
        if (roleFromLabels([l]) == null) l,
      agentLabel(roleId),
    ];
    final failure = await _ref.read(boardActionsProvider).edit(projectId, item, TaskPatch(labels: labels));
    if (failure != null) return failure;
    final number = item.number;
    if (number == null) return null;
    final existing = _ref.read(agentRunByIssueProvider((projectId, number)));
    if (existing != null) {
      if (existing.step == WorkflowStep.triage) {
        return (await apply(existing, AssignedManually(roleId))).errorOrNull;
      }
      return (await _runs.save(existing.copyWith(roleId: roleId, updatedAt: DateTime.now()))).errorOrNull;
    }
    final now = DateTime.now();
    final run = kEngine.startFromIssue(
      id: 'run-$projectId-$number',
      projectId: projectId,
      title: item.title,
      issueNumber: number,
      itemId: item.id,
      roleId: roleId,
      settings: _ref.read(appSettingsProvider).agentSettingsFor(projectId),
      now: now,
    );
    final saved = await _runs.save(run);
    if (saved case Err(:final error)) return error;
    _ref.read(agentLoopProvider).poke();
    final thread = await _chat.createThread(
      AgentThread(
        id: 'thread-${run.id}',
        projectId: projectId,
        kind: ThreadKind.task,
        title: item.title,
        runId: run.id,
        issueNumber: number,
        participants: [roleId],
        updatedAt: now,
      ),
    );
    return thread.errorOrNull is ConflictFailure ? null : thread.errorOrNull;
  }

  /// Turns auto-pick on or off for [projectId] (kept in settings).
  void setAutoPick(String projectId, bool on) {
    _ref
        .read(appSettingsProvider.notifier)
        .update((s) => s.withAgentProject(projectId, (p) => p.copyWith(autoPick: on)));
    if (on) _ref.read(agentLoopProvider).poke();
  }
}

final agentActionsProvider = Provider<AgentActions>(AgentActions.new);

/// Whether auto-pick is on for [projectId].
final autoPickProvider = Provider.family<bool, String>(
  (ref, projectId) => ref.watch(appSettingsProvider.select((s) => s.agentSettingsFor(projectId).autoPick)),
);

/// A coloured pill for [run]'s status.
class RunStatusPill extends StatelessWidget {
  const RunStatusPill(this.run, {super.key});
  final AgentRun run;

  @override
  Widget build(BuildContext context) {
    final s = runStatus(run);
    return StatusPill(label: s.label, fg: s.fg, bg: s.bg);
  }
}

/// [role]'s avatar showing what [run] means for it.
Widget avatarFor(AgentRole role, AgentRun? run, {double size = 28}) =>
    AgentAvatar(role: role, size: size, state: agentStateOf(run));
