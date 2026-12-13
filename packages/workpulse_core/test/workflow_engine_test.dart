import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  const engine = WorkflowEngine();
  final t0 = DateTime(2026, 12, 1, 9);
  const on = ProjectAgentSettings(autoPick: true);
  const gatesOff = ProjectAgentSettings(
    autoPick: true,
    gates: GateSettings(spec: false, plan: false, budget: false),
  );
  const usage = TokenUsage(input: 1000, output: 200);

  // Feeds [events] in order and collects every effect.
  (AgentRun, List<EngineEffect>) drive(
    AgentRun run,
    List<EngineEvent> events, [
    ProjectAgentSettings s = on,
  ]) {
    final effects = <EngineEffect>[];
    var r = run;
    for (final e in events) {
      final t = engine.next(r, e, s, t0);
      r = t.run;
      effects.addAll(t.effects);
    }
    return (r, effects);
  }

  AgentRun spec() => engine.startSpec(id: 'r1', projectId: 'p', title: 'Bulk download', now: t0);

  AgentRun at(WorkflowStep step, {AgentRunStatus status = AgentRunStatus.queued, bool isUi = false}) =>
      AgentRun(
        id: 'r1',
        projectId: 'p',
        title: 'Bulk download',
        issueNumber: 7,
        roleId: 'dev',
        step: step,
        status: status,
        isUi: isUi,
        size: TaskSize.m,
        createdAt: t0,
        updatedAt: t0,
      );

  // Start then succeed the current step.
  List<EngineEvent> ok({String? handoff, String? roleId, TaskSize? size, bool? isUi, int? diffLines}) => [
    const StepStarted(sessionId: 's'),
    StepSucceeded(
      usage: usage,
      handoff: handoff,
      roleId: roleId,
      size: size,
      isUi: isUi,
      diffLines: diffLines,
    ),
  ];

  test('happy path with every gate approved', () {
    final (run, effects) = drive(spec(), [
      const StepSucceeded(handoff: '## Story', usage: usage),
      const GateApproved(Gate.spec),
      const IssueCreated(7, itemId: 'item-7'),
      ...ok(roleId: 'dev', size: TaskSize.m, isUi: false),
      ...ok(handoff: 'the plan'),
      const GateApproved(Gate.plan),
      ...ok(handoff: 'report', diffLines: 120),
      ...ok(), // checks
      ...ok(), // qa
      ...ok(handoff: 'lgtm'), // review
      const PrOpened(12, branch: 'agent/7-bulk-download'),
      const GateApproved(Gate.merge),
      const PrMerged(),
    ]);
    expect(run.step, WorkflowStep.done);
    expect(run.status, AgentRunStatus.done);
    expect(run.issueNumber, 7);
    expect(run.prNumber, 12);
    expect(run.handoffs.keys, containsAll([HandoffKind.spec, HandoffKind.plan, HandoffKind.review]));
    expect(run.usage.input, 7000);
    expect(effects.whereType<CreateIssue>().single.spec, '## Story');
    expect(effects.whereType<PushAndOpenPr>(), hasLength(1));
    expect(effects.whereType<MergePr>().single.prNumber, 12);
    expect(effects.last, isA<CleanupWorktree>());
    expect(effects.whereType<RecordLesson>(), isEmpty);
  });

  test('UI tasks get a design step; L tasks bring the architect into planning', () {
    final (run, _) = drive(at(WorkflowStep.triage), [...ok(roleId: 'uiux', size: TaskSize.l)], gatesOff);
    expect(run.step, WorkflowStep.plan);
    expect(run.isUi, isTrue);
    expect(run.withArchitect, isTrue);
    expect(engine.planFor(run).roleId, 'arch');
    final (planned, _) = drive(run, ok(handoff: 'plan'), gatesOff);
    expect(planned.step, WorkflowStep.design);
    expect(engine.planFor(planned).roleId, 'uiux');
    final (designed, _) = drive(planned, ok(handoff: 'design'), gatesOff);
    expect(designed.step, WorkflowStep.code);
  });

  test('triage never routes coding to a non-coding role', () {
    final (run, _) = drive(at(WorkflowStep.triage), ok(roleId: 'principal'));
    expect(run.roleId, 'dev');
  });

  group('gates', () {
    test('spec gate: approve creates the issue, reject sends it back with feedback', () {
      final (waiting, fx) = drive(spec(), [const StepSucceeded(handoff: 'spec')]);
      expect((waiting.status, waiting.gate), (AgentRunStatus.waiting, Gate.spec));
      expect(fx.whereType<CreateIssue>(), isEmpty);

      final (rejected, _) = drive(waiting, [const GateRejected(Gate.spec, 'add size limits')]);
      expect(rejected.status, AgentRunStatus.running);
      expect(rejected.step, WorkflowStep.spec);
      expect(rejected.feedback, 'add size limits');

      final (approved, fx2) = drive(waiting, [const GateApproved(Gate.spec)]);
      expect(fx2.single, isA<CreateIssue>());
      expect(approved.gate, isNull);
    });

    test('spec gate off creates the issue straight away', () {
      final (_, fx) = drive(spec(), [const StepSucceeded(handoff: 'spec')], gatesOff);
      expect(fx.single, isA<CreateIssue>());
    });

    test('plan gate: approve moves to code, reject re-plans and records a lesson', () {
      final (waiting, _) = drive(at(WorkflowStep.plan), ok(handoff: 'plan'));
      expect((waiting.status, waiting.gate), (AgentRunStatus.waiting, Gate.plan));

      final (approved, _) = drive(waiting, [const GateApproved(Gate.plan)]);
      expect((approved.step, approved.status), (WorkflowStep.code, AgentRunStatus.queued));

      final (rejected, fx) = drive(waiting, [const GateRejected(Gate.plan, 'reuse PhotoTile')]);
      expect((rejected.step, rejected.status), (WorkflowStep.plan, AgentRunStatus.queued));
      expect(rejected.feedback, 'reuse PhotoTile');
      expect(fx.whereType<RecordLesson>().single.source, LessonSource.userRejection);
    });

    test('merge gate: approve merges, reject sends it back to code', () {
      final (waiting, _) = drive(at(WorkflowStep.review), [...ok(), const PrOpened(5)]);
      expect((waiting.status, waiting.gate), (AgentRunStatus.waiting, Gate.merge));

      final (_, fx) = drive(waiting, [const GateApproved(Gate.merge)]);
      expect(fx.single, isA<MergePr>());

      final (rejected, fx2) = drive(waiting, [const GateRejected(Gate.merge, 'rename the flag')]);
      expect((rejected.step, rejected.status), (WorkflowStep.code, AgentRunStatus.queued));
      expect(rejected.feedback, 'rename the flag');
      expect(fx2.whereType<RecordLesson>(), hasLength(1));
    });

    test('the merge gate never passes on its own, even with every gate off', () {
      final (run, fx) = drive(at(WorkflowStep.review), [...ok(), const PrOpened(5)], gatesOff);
      expect(run.gate, Gate.merge);
      expect(run.status, AgentRunStatus.waiting);
      expect(fx.whereType<MergePr>(), isEmpty);
      expect(const GateSettings(spec: false, plan: false, budget: false).isOn(Gate.merge), isTrue);
      // Nothing but the user moves it past the gate.
      final (still, _) = drive(run, [...ok(), const GateApproved(Gate.plan)], gatesOff);
      expect(still.gate, Gate.merge);
    });

    test('budget gate: pause, add tokens and continue, or stop', () {
      const tight = ProjectAgentSettings(autoPick: true, budget: TokenBudget(perTask: 1000));
      final (paused, fx) = drive(at(WorkflowStep.code), ok(diffLines: 10), tight);
      expect((paused.status, paused.gate), (AgentRunStatus.waiting, Gate.budget));
      expect(paused.step, WorkflowStep.checks);
      expect(fx.whereType<Notify>(), hasLength(1));

      final (resumed, _) = drive(paused, [const GateApproved(Gate.budget, addTokens: 5000)], tight);
      expect((resumed.status, resumed.extraBudget), (AgentRunStatus.queued, 5000));
      expect(resumed.step, WorkflowStep.checks);

      final (stopped, fx2) = drive(paused, [const GateRejected(Gate.budget, 'too expensive')], tight);
      expect(stopped.status, AgentRunStatus.cancelled);
      expect(fx2.whereType<CleanupWorktree>(), hasLength(1));
    });

    test('with the budget gate off, an over-budget run is blocked', () {
      const tight = ProjectAgentSettings(
        autoPick: true,
        budget: TokenBudget(perTask: 1000),
        gates: GateSettings(budget: false),
      );
      final (run, _) = drive(at(WorkflowStep.code), ok(), tight);
      expect(run.status, AgentRunStatus.blocked);
      expect(run.blockedReason, contains('budget'));
    });
  });

  group('failing checks', () {
    final fail = [
      const StepStarted(),
      const StepFailed('2 tests failing', failures: ['a_test.dart:3 Expected 1']),
    ];

    test('retry in the same session, then escalate once, then block with a lesson', () {
      final (first, _) = drive(at(WorkflowStep.checks), fail);
      expect((first.step, first.attempts, first.resumeSession), (WorkflowStep.code, 1, true));
      expect(first.failures, ['a_test.dart:3 Expected 1']);
      expect(engine.planFor(first.copyWith(sessionId: 'abc')).resumeSessionId, 'abc');

      final (second, fx2) = drive(first, [...ok(), ...fail]);
      expect(second.escalated, isTrue);
      expect(second.attempts, 0);
      expect(second.resumeSession, isFalse);
      expect(engine.planFor(second).model, ModelTier.opus);
      expect(fx2.whereType<Notify>(), hasLength(1));

      final (third, fx3) = drive(second, [...ok(), ...fail]);
      expect(third.status, AgentRunStatus.blocked);
      expect(third.blockedReason, contains('2 tests failing'));
      expect(fx3.whereType<RecordLesson>().single.source, LessonSource.failedChecks);
    });

    test('a pass after a failure records a lesson and resets the attempts', () {
      final (run, fx) = drive(at(WorkflowStep.checks), [...fail, ...ok(), ...ok()]);
      expect(run.step, WorkflowStep.qa);
      expect(run.attempts, 0);
      expect(run.failures, isEmpty);
      expect(fx.whereType<RecordLesson>(), hasLength(1));
    });

    test('other steps retry once and then block', () {
      final (run, _) = drive(at(WorkflowStep.qa), [
        const StepStarted(),
        const StepFailed('CLI crashed'),
        const StepStarted(),
        const StepFailed('CLI crashed'),
      ]);
      expect(run.status, AgentRunStatus.blocked);
      final (noRetry, _) = drive(at(WorkflowStep.qa), [
        const StepStarted(),
        const StepFailed('auth', retryable: false),
      ]);
      expect(noRetry.status, AgentRunStatus.blocked);
    });
  });

  test('review asks for changes at most twice, then blocks', () {
    final changes = [const StepStarted(), const ReviewChangesRequested('handle empty album')];
    final (back, fx) = drive(at(WorkflowStep.review), changes);
    expect((back.step, back.reviewRounds, back.feedback), (WorkflowStep.code, 1, 'handle empty album'));
    expect(fx.whereType<RecordLesson>().single.source, LessonSource.principalReview);

    final toReview = [...ok(), ...ok(), ...ok()]; // code, checks, qa
    final (blocked, _) = drive(back, [...toReview, ...changes, ...toReview, ...changes]);
    expect(blocked.status, AgentRunStatus.blocked);
    expect(blocked.reviewRounds, 2);
  });

  test('auto-pick off leaves the issue unassigned until the user assigns an agent', () {
    const off = ProjectAgentSettings(autoPick: false, gates: GateSettings(spec: false));
    final (run, fx) = drive(spec(), [const StepSucceeded(handoff: 's'), const IssueCreated(9)], off);
    expect((run.step, run.status), (WorkflowStep.triage, AgentRunStatus.unassigned));
    expect(fx.whereType<Notify>().single.message, contains('assign'));

    final (assigned, _) = drive(run, [const AssignedManually('ops', size: TaskSize.s)], off);
    expect(
      (assigned.step, assigned.status, assigned.roleId),
      (WorkflowStep.plan, AgentRunStatus.queued, 'ops'),
    );
  });

  test('turning auto-pick on queues a run that waited for an agent', () {
    const off = ProjectAgentSettings(autoPick: false, gates: GateSettings(spec: false));
    final (waiting, _) = drive(spec(), [const StepSucceeded(handoff: 's'), const IssueCreated(9)], off);
    expect(waiting.roleId, principalEngineer.id, reason: 'no longer the requirement engineer');

    const on = ProjectAgentSettings(autoPick: true);
    final (picked, _) = drive(waiting, [const AutoPicked()], on);
    expect((picked.step, picked.status), (WorkflowStep.triage, AgentRunStatus.queued));
    // Anything already started is left alone.
    expect(drive(picked, [const AutoPicked()], on).$1.status, AgentRunStatus.queued);
  });

  test('auto-pick on queues the principal engineer for triage', () {
    final (run, _) = drive(spec(), [
      const StepSucceeded(handoff: 's'),
      const GateApproved(Gate.spec),
      const IssueCreated(9),
    ]);
    expect((run.step, run.status, run.roleId), (WorkflowStep.triage, AgentRunStatus.queued, 'principal'));
    expect(engine.planFor(run).model, ModelTier.local);
  });

  test('a run restored after a restart continues where it stopped', () {
    final (mid, _) = drive(at(WorkflowStep.code), [const StepStarted(sessionId: 'sess-9')]);
    final restored = engine.recover(AgentRun.fromJson(mid.toJson()), t0);
    expect(restored.status, AgentRunStatus.queued);
    expect(restored.step, WorkflowStep.code);
    expect(engine.planFor(restored).resumeSessionId, 'sess-9');

    final (run, fx) = drive(restored, [...ok(), ...ok(), ...ok(), ...ok(handoff: 'ok')]);
    expect(run.step, WorkflowStep.prOpen);
    expect(fx.whereType<PushAndOpenPr>(), hasLength(1));
  });

  test('cancel and closed PRs end the run; terminal runs ignore events', () {
    final (cancelled, fx) = drive(at(WorkflowStep.code, status: AgentRunStatus.running), [const Cancelled()]);
    expect(cancelled.status, AgentRunStatus.cancelled);
    expect(fx.single, isA<CleanupWorktree>());
    final (same, fx2) = drive(cancelled, ok());
    expect(same.status, AgentRunStatus.cancelled);
    expect(fx2, isEmpty);

    final (closed, _) = drive(at(WorkflowStep.prOpen, status: AgentRunStatus.waiting), [const PrClosed()]);
    expect(closed.status, AgentRunStatus.cancelled);
  });

  test('events out of order are ignored', () {
    final queued = at(WorkflowStep.code);
    expect(engine.next(queued, const StepSucceeded(), on, t0).run, same(queued));
    expect(engine.next(queued, const GateApproved(Gate.plan), on, t0).run, same(queued));
    expect(engine.next(queued, const PrMerged(), on, t0).run, same(queued));
  });

  test('small diffs get a cheaper review model', () {
    final review = at(WorkflowStep.review);
    expect(engine.planFor(review.copyWith(diffLines: 20)).model, ModelTier.haiku);
    expect(engine.planFor(review.copyWith(diffLines: 400)).model, ModelTier.sonnet);
    expect(engine.planFor(at(WorkflowStep.checks)).model, isNull);
  });

  test('agentStateOf maps runs to avatar states', () {
    expect(agentStateOf(null), AgentState.idle);
    expect(agentStateOf(at(WorkflowStep.plan, status: AgentRunStatus.running)), AgentState.thinking);
    expect(agentStateOf(at(WorkflowStep.code, status: AgentRunStatus.running)), AgentState.working);
    expect(agentStateOf(at(WorkflowStep.plan, status: AgentRunStatus.waiting)), AgentState.waiting);
    expect(agentStateOf(at(WorkflowStep.code, status: AgentRunStatus.blocked)), AgentState.blocked);
  });

  test('autoPickEligible', () {
    expect(autoPickEligible(labels: ['spec:approved'], inBacklog: true, autoPickOn: true), isTrue);
    expect(autoPickEligible(labels: ['agent-ok', 'bug'], inBacklog: true, autoPickOn: true), isTrue);
    expect(autoPickEligible(labels: ['bug'], inBacklog: true, autoPickOn: true), isFalse);
    expect(autoPickEligible(labels: ['spec:approved'], inBacklog: true, autoPickOn: false), isFalse);
    expect(autoPickEligible(labels: ['spec:approved'], inBacklog: false, autoPickOn: true), isFalse);
    expect(
      autoPickEligible(labels: ['spec:approved', 'agent:dev'], inBacklog: true, autoPickOn: true),
      isFalse,
    );
  });
}
