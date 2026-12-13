import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import 'git_workspace.dart';
import 'resource_governor.dart';

/// What [AgentStepRunner.runStep] did.
typedef StepOutcome = ({Transition transition, Duration? retryAfter});

/// Runs one workflow step of a run for real: waits for the governor, opens
/// the worktree for steps that read or edit code, builds the prompt (stable prefix +
/// task suffix + lessons), runs Claude Code, streams its output into the run
/// log, then feeds the result to the engine and saves the run.
///
/// Deciding *when* to run a step, triage on the local model and carrying out
/// effects (PRs, lessons) belong to the orchestrator (#95).
class AgentStepRunner {
  AgentStepRunner({
    required AgentRuntime runtime,
    required AgentRunRepo runs,
    required AgentWorkspace workspace,
    required LessonStore lessons,
    required ResourceGovernor governor,
    required ProjectAgentSettings Function(String projectId) settingsFor,
    required ModelTier Function(String roleId) modelFor,
    AgentRole? Function(String roleId)? roleOf,
    String Function(String projectId)? projectRules,
    List<String> Function(String worktree)? checkTools,
    WorkflowEngine engine = const WorkflowEngine(),
    Backoff backoff = const Backoff(base: Duration(seconds: 30), max: Duration(minutes: 15)),
    DateTime Function()? clock,
  }) : _runtime = runtime,
       _runs = runs,
       _workspace = workspace,
       _lessons = lessons,
       _governor = governor,
       _settingsFor = settingsFor,
       _modelFor = modelFor,
       _roleOf = roleOf ?? roleById,
       _rules = projectRules ?? ((_) => ''),
       _checkTools = checkTools ?? ((_) => const []),
       _engine = engine,
       _backoff = backoff,
       _clock = clock ?? DateTime.now;

  final AgentRuntime _runtime;
  final AgentRunRepo _runs;
  final AgentWorkspace _workspace;
  final LessonStore _lessons;
  final ResourceGovernor _governor;
  final ProjectAgentSettings Function(String) _settingsFor;
  final ModelTier Function(String) _modelFor;
  final AgentRole? Function(String) _roleOf;
  final String Function(String) _rules;
  final List<String> Function(String) _checkTools;
  final WorkflowEngine _engine;
  final Backoff _backoff;
  final DateTime Function() _clock;

  /// Rate-limit retries per run, for the back-off.
  final _rateLimited = <String, int>{};

  /// Steps whose agent works in the run's worktree. Plan and review only read
  /// it: their roles have no tools that change files.
  static const _inWorktree = {
    WorkflowStep.plan,
    WorkflowStep.design,
    WorkflowStep.code,
    WorkflowStep.qa,
    WorkflowStep.review,
  };

  /// [handoff] replaces the stored handoff (the review gets the diff);
  /// [notes] are user messages addressed to this step's agent.
  Future<StepOutcome> runStep(AgentRun run, {String? handoff, String? notes}) async {
    StepOutcome same([Duration? after]) => (transition: Transition(run), retryAfter: after);
    if (run.status != AgentRunStatus.queued) return same();
    if (await _governor.pauseReason() case final why?) {
      await _runs.log(run.id, RunLogKind.info, why);
      return same(const Duration(minutes: 1));
    }
    final settings = _settingsFor(run.projectId);
    if (run.step == WorkflowStep.checks) return _checks(run, settings);

    final plan = _engine.planFor(run);
    final roleId = plan.roleId;
    if (roleId == null) return same(); // no model for this step (PR open)
    final role = _roleOf(roleId);
    if (role == null) {
      return _apply(run, StepFailed('Unknown role $roleId', retryable: false), settings);
    }
    // The user's model per role, except the engine's one escalation to Opus.
    final model = switch (plan.model) {
      ModelTier.local => ModelTier.local,
      ModelTier.opus when run.escalated && run.step == WorkflowStep.code => ModelTier.opus,
      _ => _modelFor(role.id),
    };
    if (model == ModelTier.local) return same(); // triage runs on the local model (#95)

    var r = run;
    String? dir;
    if (_inWorktree.contains(r.step) && r.repo != null && r.issueNumber != null) {
      final branch = r.branch ?? agentBranch(r.issueNumber!, r.title);
      final wt = await _workspace.open(r.repo!, branch);
      switch (wt) {
        case Ok(:final value):
          dir = value.path;
          if (r.branch != branch) r = r.copyWith(branch: branch);
        case Err(error: final failure):
          await _runs.log(r.id, RunLogKind.error, failure.message);
          return _apply(r, StepFailed(failure.message, retryable: false), settings);
      }
    }

    final release = role.canEdit ? await _governor.codingSlot() : null;
    try {
      return await _invoke(r, role, model, plan.resumeSessionId, dir, handoff, notes, settings);
    } finally {
      release?.call();
    }
  }

  Future<StepOutcome> _invoke(
    AgentRun run,
    AgentRole role,
    ModelTier model,
    String? resume,
    String? dir,
    String? handoff,
    String? notes,
    ProjectAgentSettings settings,
  ) async {
    final lessons = await _lessons.relevant(
      LessonQuery(projectId: run.projectId, roleId: role.id, terms: [run.title]),
    );
    final pack = buildContextPack(
      role: role,
      run: run,
      projectRules: _rules(run.projectId),
      handoff: handoff ?? run.handoffs[_previous(run.step)],
      lessons: lessons,
    );
    final inv = AgentInvocation(
      runId: run.id,
      step: run.step,
      roleId: role.id,
      model: model,
      systemPrefix: buildPrefix(role, projectRules: _rules(run.projectId)),
      prompt: notes == null || notes.trim().isEmpty
          ? pack.suffix
          : '${pack.suffix}\n\n## From the user\n${maskSecrets(notes.trim())}',
      // Edit roles may run exactly the repo's check commands, nothing else.
      allowedTools: [...role.allowedTools, if (role.canEdit && dir != null) ..._checkTools(dir)],
      maxTurns: role.maxTurns,
      workingDirectory: dir,
      resumeSessionId: resume,
    );
    await _runs.log(
      run.id,
      RunLogKind.info,
      '${resume == null ? 'Started' : 'Resumed'} ${run.step.name} on ${model.name}${dir == null ? '' : ' in ${run.branch}'}',
    );

    var r = (await _apply(run, StepStarted(sessionId: resume), settings)).transition.run;
    await for (final e in _runtime.run(inv)) {
      switch (e) {
        case RunText(:final text):
          await _runs.log(r.id, RunLogKind.text, text.length > 500 ? '${text.substring(0, 499)}…' : text);
        case RunToolUse(:final tool, :final summary):
          await _runs.log(r.id, RunLogKind.tool, summary.isEmpty ? tool : '$tool · $summary');
        case RunUsage():
          break;
        case RunResult(:final text, :final sessionId, :final usage, :final isError):
          _rateLimited.remove(r.id);
          if (sessionId.isNotEmpty && sessionId != r.sessionId) {
            r = (await _apply(r, StepStarted(sessionId: sessionId), settings, save: false)).transition.run;
            r = r.copyWith(sessionId: sessionId);
          }
          if (isError) {
            return _apply(r, StepFailed(text.isEmpty ? 'The step failed' : text, usage: usage), settings);
          }
          if (r.step == WorkflowStep.review) {
            if (reviewVerdict(text) case final notes?) {
              return _apply(r, ReviewChangesRequested(notes, usage: usage), settings);
            }
          }
          final diffLines = r.step == WorkflowStep.code && dir != null ? await _diffLines(r, dir) : null;
          return _apply(
            r,
            StepSucceeded(
              usage: usage,
              handoff: clampHandoff(text),
              sessionId: sessionId,
              diffLines: diffLines,
            ),
            settings,
          );
        case RunError(:final message, :final rateLimited):
          await _runs.log(r.id, RunLogKind.error, message);
          if (rateLimited) return _requeue(r, settings);
          return _apply(r, StepFailed(message), settings);
      }
    }
    return _apply(r, const StepFailed('Claude Code stopped without a result'), settings);
  }

  Future<int?> _diffLines(AgentRun run, String dir) async {
    final d = await _workspace.diff(
      Worktree(repo: run.repo!, path: dir, branch: run.branch ?? ''),
      maxChars: 200000,
    );
    return switch (d) {
      Ok(:final value) => countDiffLines(value),
      Err() => null,
    };
  }

  /// Rate limited: back to the queue without using up a try, after a back-off.
  Future<StepOutcome> _requeue(AgentRun run, ProjectAgentSettings settings) async {
    final n = (_rateLimited[run.id] ?? 0) + 1;
    _rateLimited[run.id] = n;
    final wait = _backoff.after(n);
    final queued = run.copyWith(
      status: AgentRunStatus.queued,
      resumeSession: run.sessionId != null,
      updatedAt: _clock(),
    );
    await _runs.save(queued);
    await _runs.log(run.id, RunLogKind.info, 'Rate limited: trying again in ${wait.inSeconds} s');
    return (transition: Transition(queued), retryAfter: wait);
  }

  Future<StepOutcome> _checks(AgentRun run, ProjectAgentSettings settings) async {
    if (run.repo == null || run.branch == null) {
      return _apply(run, const StepFailed('No worktree to check', retryable: false), settings);
    }
    final started = (await _apply(run, const StepStarted(), settings)).transition.run;
    await _runs.log(run.id, RunLogKind.info, 'Running the checks');
    final wt = Worktree(repo: run.repo!, path: '', branch: run.branch!);
    final opened = await _workspace.open(wt.repo, wt.branch);
    if (opened case Err(error: final failure)) {
      return _apply(started, StepFailed(failure.message, retryable: false), settings);
    }
    final report = await _workspace.runChecks((opened as Ok<Worktree, AppFailure>).value);
    return switch (report) {
      Ok(value: CheckReport(passed: true, :final diffLines)) => _apply(
        started,
        StepSucceeded(diffLines: diffLines),
        settings,
      ),
      Ok(value: CheckReport(:final failures)) => _logged(started, failures, settings),
      Err(error: final failure) => _apply(started, StepFailed(failure.message, retryable: false), settings),
    };
  }

  Future<StepOutcome> _logged(AgentRun run, List<String> failures, ProjectAgentSettings settings) async {
    for (final l in failures.take(5)) {
      await _runs.log(run.id, RunLogKind.error, l);
    }
    return _apply(run, StepFailed('Checks failed', failures: failures), settings);
  }

  Future<StepOutcome> _apply(
    AgentRun run,
    EngineEvent event,
    ProjectAgentSettings settings, {
    bool save = true,
  }) async {
    final t = _engine.next(run, event, settings, _clock());
    if (save && t.run != run) await _runs.save(t.run);
    return (transition: t, retryAfter: null);
  }

  /// The handoff a step starts from.
  static HandoffKind? _previous(WorkflowStep step) => switch (step) {
    WorkflowStep.plan => HandoffKind.spec,
    WorkflowStep.design || WorkflowStep.code => HandoffKind.plan,
    WorkflowStep.qa || WorkflowStep.review => HandoffKind.report,
    _ => null,
  };
}

/// Changed lines in a unified diff (added plus removed, headers excluded).
int countDiffLines(String diff) => diff
    .split('\n')
    .where((l) => (l.startsWith('+') && !l.startsWith('+++')) || (l.startsWith('-') && !l.startsWith('---')))
    .length;

/// The review's notes when it asks for changes (`VERDICT: CHANGES`), else null.
String? reviewVerdict(String reply) {
  final m = RegExp(
    r'^\s*\**VERDICT:?\**\s*(APPROVE|CHANGES)\b',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(reply);
  if (m == null || m.group(1)!.toUpperCase() != 'CHANGES') return null;
  final notes = reply.replaceFirst(m.group(0)!, '').trim();
  return notes.isEmpty ? 'The review asked for changes' : notes;
}

/// A handoff cut to `kMaxHandoffTokens` (never whole transcripts).
String clampHandoff(String text) {
  final max = kMaxHandoffTokens * 4;
  return text.length <= max ? text : '${text.substring(0, max)}\n[…cut]';
}
