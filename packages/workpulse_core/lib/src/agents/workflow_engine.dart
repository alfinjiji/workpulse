import 'package:meta/meta.dart';

import '../models/agents.dart';
import 'budget.dart';
import 'roles.dart';

// The workflow as a pure state machine (#92). The app's loop (#95) feeds it
// events from the CLI, the checks runner, GitHub and the user, persists the
// returned run, and carries out the returned effects. No I/O here, so every
// path (gates, retries, escalation, budgets, restart) is unit-tested.

/// Label that marks an issue as ready for agents.
const kSpecApprovedLabel = 'spec:approved';
const kAgentOkLabel = 'agent-ok';

/// Diffs smaller than this get a cheaper review model.
const kSmallDiffLines = 80;

// --- Events ------------------------------------------------------------------

sealed class EngineEvent {
  const EngineEvent();
}

/// The CLI started the run's current step.
final class StepStarted extends EngineEvent {
  const StepStarted({this.sessionId});
  final String? sessionId;
}

/// The current step finished well. Triage fills [roleId], [size] and [isUi];
/// code fills [diffLines]; steps that hand over fill [handoff].
final class StepSucceeded extends EngineEvent {
  const StepSucceeded({
    this.usage = TokenUsage.zero,
    this.handoff,
    this.roleId,
    this.size,
    this.isUi,
    this.diffLines,
    this.sessionId,
  });
  final TokenUsage usage;
  final String? handoff;
  final String? roleId;
  final TaskSize? size;
  final bool? isUi;
  final int? diffLines;
  final String? sessionId;
}

/// The current step failed. For [WorkflowStep.checks], [failures] are the
/// trimmed failing lines. [retryable] is false for errors a retry won't fix.
final class StepFailed extends EngineEvent {
  const StepFailed(
    this.reason, {
    this.failures = const [],
    this.usage = TokenUsage.zero,
    this.retryable = true,
  });
  final String reason;
  final List<String> failures;
  final TokenUsage usage;
  final bool retryable;
}

/// The principal engineer's review asks for changes.
final class ReviewChangesRequested extends EngineEvent {
  const ReviewChangesRequested(this.notes, {this.usage = TokenUsage.zero});
  final String notes;
  final TokenUsage usage;
}

final class GateApproved extends EngineEvent {
  const GateApproved(this.gate, {this.addTokens = 0});
  final Gate gate;

  /// For [Gate.budget]: tokens added to the task's cap.
  final int addTokens;
}

final class GateRejected extends EngineEvent {
  const GateRejected(this.gate, this.reason);
  final Gate gate;
  final String reason;
}

/// The spec's issue exists on the board.
final class IssueCreated extends EngineEvent {
  const IssueCreated(this.number, {this.itemId});
  final int number;
  final String? itemId;
}

/// The user assigned an agent on the board (auto-pick off).
final class AssignedManually extends EngineEvent {
  const AssignedManually(this.roleId, {this.size});
  final String roleId;
  final TaskSize? size;
}

/// Auto-pick was turned on while the run waited for an agent.
final class AutoPicked extends EngineEvent {
  const AutoPicked();
}

final class PrOpened extends EngineEvent {
  const PrOpened(this.number, {this.branch});
  final int number;
  final String? branch;
}

final class PrMerged extends EngineEvent {
  const PrMerged();
}

final class PrClosed extends EngineEvent {
  const PrClosed();
}

final class Cancelled extends EngineEvent {
  const Cancelled();
}

// --- Effects -----------------------------------------------------------------

sealed class EngineEffect {
  const EngineEffect();
}

/// Create the issue from the spec handoff and put it in Backlog.
final class CreateIssue extends EngineEffect {
  const CreateIssue(this.spec);
  final String spec;
}

/// Push the run's branch and open a PR.
final class PushAndOpenPr extends EngineEffect {
  const PushAndOpenPr();
}

/// Merge the PR (only after the user approved the merge gate).
final class MergePr extends EngineEffect {
  const MergePr(this.prNumber);
  final int prNumber;
}

/// Tell the user (desktop notification + chat event line).
final class Notify extends EngineEffect {
  const Notify(this.message);
  final String message;
}

/// Ask the local model to write a lesson from [evidence].
final class RecordLesson extends EngineEffect {
  const RecordLesson(this.source, this.evidence, {this.roleId});
  final LessonSource source;
  final String evidence;
  final String? roleId;
}

/// Remove the run's git worktree.
final class CleanupWorktree extends EngineEffect {
  const CleanupWorktree();
}

// --- Engine ------------------------------------------------------------------

@immutable
class Transition {
  const Transition(this.run, [this.effects = const []]);
  final AgentRun run;
  final List<EngineEffect> effects;
}

/// Who runs a step, on which model, and whether it resumes a session.
@immutable
class StepPlan {
  const StepPlan({required this.roleId, required this.model, this.resumeSessionId});

  /// Null for steps without a model ([WorkflowStep.checks], [WorkflowStep.prOpen]).
  final String? roleId;
  final ModelTier? model;
  final String? resumeSessionId;
}

class WorkflowEngine {
  const WorkflowEngine({this.maxAttempts = 2, this.maxReviewRounds = 2});

  /// Tries of a failing step before escalation (code) or blocking (others).
  final int maxAttempts;
  final int maxReviewRounds;

  /// A new run for a requirement chat: the requirement engineer at work.
  AgentRun startSpec({
    required String id,
    required String projectId,
    required String title,
    required DateTime now,
  }) => AgentRun(
    id: id,
    projectId: projectId,
    title: title,
    roleId: requirementEngineer.id,
    step: WorkflowStep.spec,
    status: AgentRunStatus.running,
    createdAt: now,
    updatedAt: now,
  );

  /// A run for an issue already in Backlog (written by hand, or picked up).
  AgentRun startFromIssue({
    required String id,
    required String projectId,
    required String title,
    required int issueNumber,
    required ProjectAgentSettings settings,
    required DateTime now,
    String? itemId,
    String? roleId,
  }) => AgentRun(
    id: id,
    projectId: projectId,
    title: title,
    issueNumber: issueNumber,
    itemId: itemId,
    roleId: roleId ?? principalEngineer.id,
    step: roleId == null ? WorkflowStep.triage : WorkflowStep.plan,
    status: roleId != null || settings.autoPick ? AgentRunStatus.queued : AgentRunStatus.unassigned,
    createdAt: now,
    updatedAt: now,
  );

  /// A run loaded after the app restarted: a step that was running is
  /// started again, resuming its session when there is one.
  AgentRun recover(AgentRun run, DateTime now) => run.status == AgentRunStatus.running
      ? run.copyWith(status: AgentRunStatus.queued, resumeSession: run.sessionId != null, updatedAt: now)
      : run;

  Transition next(AgentRun run, EngineEvent event, ProjectAgentSettings settings, DateTime now) {
    if (run.status.isTerminal) return Transition(run);
    final r = run.copyWith(updatedAt: now);
    return switch (event) {
      Cancelled() => _end(r, AgentRunStatus.cancelled, 'Cancelled'),
      PrClosed() => _end(r, AgentRunStatus.cancelled, 'PR closed without merging'),
      StepStarted(:final sessionId) =>
        r.status == AgentRunStatus.queued ||
                (r.status == AgentRunStatus.running && r.step == WorkflowStep.spec)
            ? Transition(
                r.copyWith(status: AgentRunStatus.running, sessionId: sessionId, resumeSession: false),
              )
            : Transition(run),
      StepSucceeded() =>
        r.status == AgentRunStatus.running ? _succeeded(r, event, settings) : Transition(run),
      StepFailed() => r.status == AgentRunStatus.running ? _failed(r, event, settings) : Transition(run),
      ReviewChangesRequested() =>
        r.status == AgentRunStatus.running && r.step == WorkflowStep.review
            ? _changes(r, event, settings)
            : Transition(run),
      GateApproved() =>
        r.status == AgentRunStatus.waiting && r.gate == event.gate
            ? _approved(r, event, settings)
            : Transition(run),
      GateRejected() =>
        r.status == AgentRunStatus.waiting && r.gate == event.gate
            ? _rejected(r, event, settings)
            : Transition(run),
      IssueCreated(:final number, :final itemId) =>
        r.step == WorkflowStep.spec &&
                r.status == AgentRunStatus.running &&
                r.gate == null &&
                r.handoffs.containsKey(HandoffKind.spec)
            ? _issueCreated(r, number, itemId, settings)
            : Transition(run),
      AssignedManually(:final roleId, :final size) =>
        r.step == WorkflowStep.triage &&
                (r.status == AgentRunStatus.unassigned || r.status == AgentRunStatus.queued)
            ? _queue(r.copyWith(roleId: roleId, size: size ?? TaskSize.m, step: WorkflowStep.plan), settings)
            : Transition(run),
      AutoPicked() =>
        r.step == WorkflowStep.triage && r.status == AgentRunStatus.unassigned
            ? _queue(r.copyWith(roleId: principalEngineer.id), settings)
            : Transition(run),
      PrOpened(:final number, :final branch) =>
        r.step == WorkflowStep.prOpen && r.status != AgentRunStatus.waiting
            ? Transition(
                r.copyWith(
                  status: AgentRunStatus.waiting,
                  gate: Gate.merge,
                  prNumber: number,
                  branch: branch,
                ),
                [Notify('PR #$number is ready for your review')],
              )
            : Transition(run),
      PrMerged() =>
        r.step == WorkflowStep.prOpen && r.prNumber != null
            ? Transition(r.copyWith(step: WorkflowStep.done, status: AgentRunStatus.done, clearGate: true), [
                const CleanupWorktree(),
              ])
            : Transition(run),
    };
  }

  /// Who runs [run]'s current step and on which model.
  StepPlan planFor(AgentRun run) {
    final resume = run.resumeSession ? run.sessionId : null;
    StepPlan plan(String roleId, ModelTier model) =>
        StepPlan(roleId: roleId, model: model, resumeSessionId: resume);
    ModelTier tierOf(String id) => roleById(id)?.defaultModel ?? ModelTier.sonnet;
    return switch (run.step) {
      WorkflowStep.spec => plan(requirementEngineer.id, requirementEngineer.defaultModel),
      WorkflowStep.triage => plan(principalEngineer.id, ModelTier.local),
      WorkflowStep.plan =>
        run.withArchitect
            ? plan(seniorArchitect.id, seniorArchitect.defaultModel)
            : plan(principalEngineer.id, principalEngineer.defaultModel),
      WorkflowStep.design => plan(uiUxEngineer.id, uiUxEngineer.defaultModel),
      WorkflowStep.code => plan(run.roleId, run.escalated ? ModelTier.opus : tierOf(run.roleId)),
      WorkflowStep.qa => plan(qaEngineer.id, qaEngineer.defaultModel),
      WorkflowStep.review => plan(
        principalEngineer.id,
        (run.diffLines ?? kSmallDiffLines) < kSmallDiffLines
            ? ModelTier.haiku
            : principalEngineer.defaultModel,
      ),
      WorkflowStep.checks ||
      WorkflowStep.prOpen ||
      WorkflowStep.done => const StepPlan(roleId: null, model: null),
    };
  }

  // A run becomes queued only through here, so the budget is checked before
  // every step that spends tokens.
  Transition _queue(AgentRun run, ProjectAgentSettings settings, [List<EngineEffect> effects = const []]) {
    if (isOverTaskBudget(run, settings.budget)) {
      if (settings.gates.budget) {
        return Transition(run.copyWith(status: AgentRunStatus.waiting, gate: Gate.budget), [
          ...effects,
          Notify('“${run.title}” used its token budget'),
        ]);
      }
      return Transition(run.copyWith(status: AgentRunStatus.blocked, blockedReason: 'Token budget used up'), [
        ...effects,
        Notify('“${run.title}” stopped: token budget used up'),
      ]);
    }
    return Transition(
      run.copyWith(status: AgentRunStatus.queued, clearGate: true, clearBlockedReason: true),
      effects,
    );
  }

  Transition _end(AgentRun run, AgentRunStatus status, String reason) => Transition(
    run.copyWith(status: status, clearGate: true, blockedReason: reason),
    [if (run.branch != null || run.step.index >= WorkflowStep.code.index) const CleanupWorktree()],
  );

  Transition _block(AgentRun run, String reason, [List<EngineEffect> effects = const []]) => Transition(
    run.copyWith(status: AgentRunStatus.blocked, blockedReason: reason, clearGate: true),
    [...effects, Notify('“${run.title}” is blocked: $reason')],
  );

  Map<HandoffKind, String> _withHandoff(AgentRun run, HandoffKind kind, String? text) =>
      text == null ? run.handoffs : {...run.handoffs, kind: text};

  Transition _succeeded(AgentRun run, StepSucceeded e, ProjectAgentSettings settings) {
    final r = run.copyWith(
      usage: run.usage + e.usage,
      sessionId: e.sessionId,
      clearFeedback: true,
      resumeSession: false,
    );
    switch (r.step) {
      case WorkflowStep.spec:
        final done = r.copyWith(handoffs: _withHandoff(r, HandoffKind.spec, e.handoff));
        final spec = done.handoffs[HandoffKind.spec] ?? '';
        if (settings.gates.spec) {
          return Transition(done.copyWith(status: AgentRunStatus.waiting, gate: Gate.spec), [
            const Notify('A spec is ready for your approval'),
          ]);
        }
        return Transition(done, [CreateIssue(spec)]);
      case WorkflowStep.triage:
        final size = e.size ?? TaskSize.m;
        final role = e.roleId != null && codingRoleIds.contains(e.roleId) ? e.roleId! : fullStackEngineer.id;
        return _queue(
          r.copyWith(
            roleId: role,
            size: size,
            isUi: e.isUi ?? role == uiUxEngineer.id,
            withArchitect: size.isLarge,
            step: WorkflowStep.plan,
            clearSession: true,
          ),
          settings,
        );
      case WorkflowStep.plan:
        final planned = r.copyWith(
          handoffs: _withHandoff(r, HandoffKind.plan, e.handoff),
          clearSession: true,
        );
        if (settings.gates.plan) {
          return Transition(planned.copyWith(status: AgentRunStatus.waiting, gate: Gate.plan), [
            Notify('The plan for “${r.title}” is ready for your approval'),
          ]);
        }
        return _afterPlan(planned, settings);
      case WorkflowStep.design:
        return _queue(
          r.copyWith(
            handoffs: _withHandoff(r, HandoffKind.design, e.handoff),
            step: WorkflowStep.code,
            clearSession: true,
          ),
          settings,
        );
      case WorkflowStep.code:
        return _queue(
          r.copyWith(
            handoffs: _withHandoff(r, HandoffKind.report, e.handoff),
            diffLines: e.diffLines,
            step: WorkflowStep.checks,
          ),
          settings,
        );
      case WorkflowStep.checks:
        // Passing after a failure: the fix is worth remembering.
        final learned = r.attempts > 0 || r.escalated
            ? [RecordLesson(LessonSource.failedChecks, run.failures.join('\n'), roleId: r.roleId)]
            : const <EngineEffect>[];
        return _queue(
          r.copyWith(step: WorkflowStep.qa, attempts: 0, failures: const [], clearSession: true),
          settings,
          learned,
        );
      case WorkflowStep.qa:
        return _queue(
          r.copyWith(
            handoffs: _withHandoff(r, HandoffKind.report, e.handoff),
            step: WorkflowStep.review,
            clearSession: true,
          ),
          settings,
        );
      case WorkflowStep.review:
        return Transition(
          r.copyWith(
            handoffs: _withHandoff(r, HandoffKind.review, e.handoff),
            step: WorkflowStep.prOpen,
            clearSession: true,
          ),
          [const PushAndOpenPr()],
        );
      case WorkflowStep.prOpen:
      case WorkflowStep.done:
        return Transition(run);
    }
  }

  Transition _afterPlan(AgentRun run, ProjectAgentSettings settings) => _queue(
    run.copyWith(step: run.isUi ? WorkflowStep.design : WorkflowStep.code, clearGate: true),
    settings,
  );

  Transition _failed(AgentRun run, StepFailed e, ProjectAgentSettings settings) {
    final r = run.copyWith(usage: run.usage + e.usage);
    if (r.step == WorkflowStep.checks) {
      final attempts = r.attempts + 1;
      final failing = r.copyWith(failures: e.failures, step: WorkflowStep.code);
      if (r.escalated) {
        // The one try on the strongest model failed too.
        return _block(
          r.copyWith(failures: e.failures, attempts: attempts),
          'Checks still fail: ${e.reason}',
          [RecordLesson(LessonSource.failedChecks, e.failures.join('\n'), roleId: r.roleId)],
        );
      }
      if (attempts < maxAttempts) {
        // Fix it in the same session: the coder already has the context.
        return _queue(failing.copyWith(attempts: attempts, resumeSession: true), settings);
      }
      // One try on the strongest model, in a fresh session.
      return _queue(
        failing.copyWith(attempts: 0, escalated: true, resumeSession: false, clearSession: true),
        settings,
        [Notify('“${r.title}”: checks failed $attempts times, trying a stronger model')],
      );
    }
    if (r.step == WorkflowStep.spec) {
      return _block(r, e.reason);
    }
    final attempts = r.attempts + 1;
    if (e.retryable && attempts < maxAttempts) {
      return _queue(r.copyWith(attempts: attempts, resumeSession: r.sessionId != null), settings);
    }
    return _block(r.copyWith(attempts: attempts), e.reason);
  }

  Transition _changes(AgentRun run, ReviewChangesRequested e, ProjectAgentSettings settings) {
    final r = run.copyWith(usage: run.usage + e.usage);
    final lesson = RecordLesson(LessonSource.principalReview, e.notes, roleId: r.roleId);
    if (r.reviewRounds >= maxReviewRounds) {
      return _block(r, 'Review still asks for changes after $maxReviewRounds rounds', [lesson]);
    }
    return _queue(
      r.copyWith(
        step: WorkflowStep.code,
        reviewRounds: r.reviewRounds + 1,
        feedback: e.notes,
        clearSession: true,
        resumeSession: false,
      ),
      settings,
      [lesson],
    );
  }

  Transition _approved(AgentRun run, GateApproved e, ProjectAgentSettings settings) {
    final r = run.copyWith(clearGate: true);
    switch (e.gate) {
      case Gate.spec:
        return Transition(r.copyWith(status: AgentRunStatus.running), [
          CreateIssue(r.handoffs[HandoffKind.spec] ?? ''),
        ]);
      case Gate.plan:
        return _afterPlan(r, settings);
      case Gate.budget:
        return _queue(r.copyWith(extraBudget: r.extraBudget + e.addTokens), settings);
      case Gate.merge:
        final pr = r.prNumber;
        if (pr == null) return Transition(run);
        return Transition(r.copyWith(status: AgentRunStatus.running), [MergePr(pr)]);
    }
  }

  Transition _rejected(AgentRun run, GateRejected e, ProjectAgentSettings settings) {
    final r = run.copyWith(clearGate: true, feedback: e.reason);
    final lesson = RecordLesson(LessonSource.userRejection, e.reason, roleId: r.roleId);
    switch (e.gate) {
      case Gate.spec:
        // Back to the requirement engineer, who revises with the feedback.
        return Transition(r.copyWith(status: AgentRunStatus.running));
      case Gate.plan:
        return _queue(r.copyWith(step: WorkflowStep.plan, clearSession: true), settings, [lesson]);
      case Gate.budget:
        return _end(r, AgentRunStatus.cancelled, 'Stopped at the token budget');
      case Gate.merge:
        return _queue(r.copyWith(step: WorkflowStep.code, clearSession: true, reviewRounds: 0), settings, [
          lesson,
        ]);
    }
  }

  Transition _issueCreated(AgentRun run, int number, String? itemId, ProjectAgentSettings settings) {
    // The spec is written: the run is the principal engineer's until a coder
    // is chosen.
    final r = run.copyWith(
      issueNumber: number,
      itemId: itemId,
      roleId: principalEngineer.id,
      step: WorkflowStep.triage,
      clearSession: true,
    );
    if (!settings.autoPick) {
      return Transition(r.copyWith(status: AgentRunStatus.unassigned), [
        Notify('Issue #$number is in Backlog: assign an agent on the board'),
      ]);
    }
    return _queue(r, settings, [Notify('Issue #$number created')]);
  }
}

/// What an avatar shows for [run].
AgentState agentStateOf(AgentRun? run) {
  if (run == null) return AgentState.idle;
  return switch (run.status) {
    AgentRunStatus.running => switch (run.step) {
      WorkflowStep.spec ||
      WorkflowStep.triage ||
      WorkflowStep.plan ||
      WorkflowStep.review => AgentState.thinking,
      _ => AgentState.working,
    },
    AgentRunStatus.waiting => AgentState.waiting,
    AgentRunStatus.blocked => AgentState.blocked,
    AgentRunStatus.done => AgentState.done,
    AgentRunStatus.queued || AgentRunStatus.unassigned || AgentRunStatus.cancelled => AgentState.idle,
  };
}

/// Whether the principal engineer may pick an issue up on its own.
bool autoPickEligible({required Iterable<String> labels, required bool inBacklog, required bool autoPickOn}) {
  if (!autoPickOn || !inBacklog) return false;
  final set = labels.toSet();
  return (set.contains(kSpecApprovedLabel) || set.contains(kAgentOkLabel)) && roleFromLabels(set) == null;
}
