import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/agents/data/agent_step_runner.dart';
import 'package:workpulse/features/agents/data/resource_governor.dart';
import 'package:workpulse_core/workpulse_core.dart';

const repo = RepoRef('alfinjiji', 'nestofar');
final at = DateTime(2026, 12, 12, 10);

AgentRun codeRun({
  String? sessionId,
  bool resume = false,
  WorkflowStep step = WorkflowStep.code,
  String? branch,
}) => AgentRun(
  id: 'run-7',
  projectId: 'nestofar',
  title: 'Face-grouping job queue',
  roleId: 'dev',
  step: step,
  status: AgentRunStatus.queued,
  repo: repo,
  issueNumber: 62,
  branch: branch,
  sessionId: sessionId,
  resumeSession: resume,
  handoffs: const {HandoffKind.plan: 'Reuse the thumbnail queue.'},
  createdAt: at,
  updatedAt: at,
);

void main() {
  late FakeAgentRuntime runtime;
  late FakeAgentRunRepo runs;
  late FakeAgentWorkspace workspace;
  late ResourceGovernor governor;
  String? paused;

  AgentStepRunner runner() => AgentStepRunner(
    runtime: runtime,
    runs: runs,
    workspace: workspace,
    lessons: FakeLessonStore(clock: () => at),
    governor: governor,
    settingsFor: (_) => const ProjectAgentSettings(),
    modelFor: (_) => ModelTier.sonnet,
    clock: () => at,
  );

  setUp(() {
    runs = FakeAgentRunRepo(runs: const []);
    workspace = FakeAgentWorkspace();
    paused = null;
    governor = _Governor(() => paused);
    runtime = FakeAgentRuntime(
      script: (_) => const [
        RunToolUse('Read', summary: 'face_queue.ts'),
        RunText('Reusing the thumbnail queue.'),
        RunResult(
          text: 'Done: queue added.',
          sessionId: 'sess-9',
          usage: TokenUsage(input: 1200, output: 300),
        ),
      ],
    );
  });

  test('a code step runs in its worktree, streams into the run log and hands over to the checks', () async {
    final out = await runner().runStep(codeRun());
    final inv = runtime.invocations.single;
    expect(inv.workingDirectory, '/tmp/workpulse/worktrees/nestofar/agent/62-face-grouping-job-queue');
    expect(inv.model, ModelTier.sonnet);
    expect(inv.prompt, contains('Reuse the thumbnail queue.'));
    expect(inv.allowedTools, isNot(contains('Bash')));
    expect(inv.resumeSessionId, isNull);

    final run = out.transition.run;
    expect((run.step, run.status), (WorkflowStep.checks, AgentRunStatus.queued));
    expect(run.branch, 'agent/62-face-grouping-job-queue');
    expect(run.sessionId, 'sess-9');
    expect(run.usage.weighted, 1500);
    expect(await runs.byId('run-7'), run);
    final log = (await runs.watchLog('run-7').first).map((l) => (l.kind, l.body));
    expect(log, [
      (RunLogKind.info, 'Started code on sonnet in agent/62-face-grouping-job-queue'),
      (RunLogKind.tool, 'Read · face_queue.ts'),
      (RunLogKind.text, 'Reusing the thumbnail queue.'),
    ]);
    expect(governor.activeCoding, 0, reason: 'the coding slot is given back');
  });

  test('plan and review run in the worktree too, so they can read the code', () async {
    for (final step in [WorkflowStep.plan, WorkflowStep.review]) {
      await runner().runStep(codeRun(step: step));
      final inv = runtime.invocations.last;
      expect(inv.workingDirectory, endsWith('agent/62-face-grouping-job-queue'), reason: step.name);
      expect(inv.allowedTools, ['Read', 'Grep', 'Glob'], reason: step.name);
    }
  });

  test('a run recovered after a restart resumes its session', () async {
    await runner().runStep(codeRun(sessionId: 'sess-1', resume: true, branch: 'agent/62-x'));
    expect(runtime.invocations.single.resumeSessionId, 'sess-1');
    expect((await runs.watchLog('run-7').first).first.body, startsWith('Resumed code'));
  });

  test('rate limited: back in the queue after a back-off, without using a try', () async {
    runtime.script = (_) => const [RunError('429', rateLimited: true)];
    final r = runner();
    final first = await r.runStep(codeRun(sessionId: 's'));
    expect(first.retryAfter, const Duration(seconds: 30));
    expect((first.transition.run.status, first.transition.run.attempts), (AgentRunStatus.queued, 0));
    expect(first.transition.run.resumeSession, isTrue);
    final second = await r.runStep(first.transition.run);
    expect(second.retryAfter, const Duration(seconds: 60));
  });

  test('a failed step counts a try', () async {
    runtime.script = (_) => const [
      RunResult(text: 'Stopped: hit the turn limit', sessionId: 's', usage: TokenUsage.zero, isError: true),
    ];
    final run = (await runner().runStep(codeRun())).transition.run;
    expect((run.status, run.attempts), (AgentRunStatus.queued, 1));
  });

  test('waits while the governor pauses, and only queued runs start', () async {
    paused = 'Paused: less than 1.2 GB of memory free';
    final out = await runner().runStep(codeRun());
    expect(out.retryAfter, const Duration(minutes: 1));
    expect(runtime.invocations, isEmpty);
    expect((await runs.watchLog('run-7').first).single.body, paused);

    paused = null;
    final waiting = codeRun().copyWith(status: AgentRunStatus.waiting, gate: Gate.plan);
    await runner().runStep(waiting);
    expect(runtime.invocations, isEmpty);
  });

  test('failing checks go back to coding with the trimmed lines', () async {
    workspace.checkResults.add(
      const CheckReport(passed: false, failures: [r'$ flutter test', 'test/a_test.dart:3: Expected 1']),
    );
    final run = (await runner().runStep(codeRun(step: WorkflowStep.checks, branch: 'agent/62-x')))
        .transition
        .run;
    expect(run.step, WorkflowStep.code);
    expect(run.failures, contains('test/a_test.dart:3: Expected 1'));
    expect(runtime.invocations, isEmpty, reason: 'checks run no model');
  });

  test('a worktree that cannot be made blocks the step', () async {
    workspace.failWrites = true;
    final run = (await runner().runStep(codeRun())).transition.run;
    expect(run.status, isNot(AgentRunStatus.running));
    expect(runtime.invocations, isEmpty);
  });
}

class _Governor extends ResourceGovernor {
  _Governor(this._why) : super(concurrency: () => 1, pauseLowRam: () => true, pauseOnBattery: () => true);
  final String? Function() _why;

  @override
  Future<String?> pauseReason() async => _why();
}
