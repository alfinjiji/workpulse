import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/agents/data/agent_scheduler.dart';
import 'package:workpulse/features/agents/data/agent_step_runner.dart';
import 'package:workpulse/features/agents/data/checks_runner.dart';
import 'package:workpulse/features/agents/data/git_workspace.dart';
import 'package:workpulse/features/agents/data/lesson_capture.dart';
import 'package:workpulse/features/agents/data/resource_governor.dart';
import 'package:workpulse_core/workpulse_core.dart';

// The run loop end to end (#95): a fake Claude Code runtime and local model,
// a real temp git repo with real worktrees and checks, an in-memory board.

const repo = RepoRef('alfinjiji', 'nestofar');
const project = 'nestofar';
final at = DateTime(2026, 12, 12, 10);
const engine = WorkflowEngine();

const backlog = BoardColumn(id: 'col-backlog', name: 'Backlog', position: 0);
const ready = BoardColumn(id: 'col-ready', name: 'Ready', position: 1);
const inProgress = BoardColumn(id: 'col-progress', name: 'In progress', position: 2);
const inReview = BoardColumn(id: 'col-review', name: 'In review', position: 3);
const blocked = BoardColumn(id: 'col-blocked', name: 'Blocked', position: 4);

BoardItem issue(
  int n,
  String title, {
  List<String> labels = const ['agent-ok'],
  String column = 'col-backlog',
}) => BoardItem(
  id: 'item-$n',
  kind: BoardItemKind.issue,
  number: n,
  title: title,
  body: 'Acceptance: it works.',
  labels: labels,
  statusOptionId: column,
  repo: repo,
  updatedAt: at,
);

/// A board the test controls; moves land on it.
class TestBoard extends FakeGitHubBoardRepo {
  TestBoard(List<BoardItem> items)
    : board = ValueStream(
        Board(
          projectId: project,
          title: 'Nestofar',
          repo: repo,
          columns: const [backlog, ready, inProgress, inReview, blocked],
          items: items,
        ),
      );

  final ValueStream<Board> board;

  String columnOf(int n) => board.value.items.firstWhere((i) => i.number == n).statusOptionId;

  @override
  Stream<Board> watchBoard(String projectId) => board.stream;

  @override
  Future<AppResult<void>> moveItem(
    String projectId,
    String itemId,
    String toStatusOptionId, {
    CardPosition? position,
  }) async {
    final b = board.value;
    board.value = Board(
      projectId: b.projectId,
      title: b.title,
      repo: b.repo,
      columns: b.columns,
      items: [for (final i in b.items) i.id == itemId ? i.copyWith(statusOptionId: toStatusOptionId) : i],
    );
    return const Ok(null);
  }
}

void git(List<String> args, String dir) {
  final r = Process.runSync('git', [
    '-c',
    'user.name=t',
    '-c',
    'user.email=t@example.com',
    '-c',
    'init.defaultBranch=main',
    ...args,
  ], workingDirectory: dir);
  if (r.exitCode != 0) throw StateError('git ${args.join(' ')}: ${r.stderr}');
}

void main() {
  late Directory tmp;
  late String clone;
  late FakeAgentRunRepo runs;
  late FakeAgentChatRepo chats;
  late FakeLessonStore lessonStore;
  late FakeAgentPublisher publisher;
  late FakeLocalModel local;
  late FakeAgentRuntime runtime;
  late GitAgentWorkspace workspace;
  late TestBoard board;
  late List<AppNotification> notified;
  late ProjectAgentSettings settings;
  late List<AgentRole> custom;

  /// How the coder behaves: called with the worktree and the invocation.
  late void Function(String dir, AgentInvocation inv) coder;

  /// The reviewer's reply.
  var review = 'VERDICT: APPROVE\nClean and small.';

  AgentRole? roleOf(String id) => roleById(id, roles: [...builtInRoles, ...custom]);

  AgentScheduler scheduler() {
    final governor = ResourceGovernor(
      concurrency: () => 1,
      pauseLowRam: () => false,
      pauseOnBattery: () => false,
    );
    final steps = AgentStepRunner(
      runtime: runtime,
      runs: runs,
      workspace: workspace,
      lessons: lessonStore,
      governor: governor,
      settingsFor: (_) => settings,
      modelFor: (id) => roleOf(id)?.defaultModel ?? ModelTier.sonnet,
      roleOf: roleOf,
      checkTools: (dir) => checkTools(checkCommands(dir)),
      clock: () => at,
    );
    return AgentScheduler(
      runs: runs,
      chats: chats,
      board: board,
      steps: steps,
      workspace: workspace,
      publisher: publisher,
      localModel: local,
      lessons: LessonCapture(model: local, lessons: lessonStore, clock: () => at),
      lessonStore: lessonStore,
      notify: (n) async => notified.add(n),
      settingsFor: (_) => settings,
      autoPickProjects: () => [project],
      enabled: () => true,
      clock: () => at,
    );
  }

  /// What the user does in the run drawer: the engine step, then the loop.
  Future<AgentRun> approve(AgentScheduler loop, String runId, Gate gate) async {
    final before = (await runs.byId(runId))!;
    final t = engine.next(before, GateApproved(gate), settings, at);
    await runs.save(t.run);
    await loop.handle(before, t);
    await loop.drain();
    return (await runs.byId(runId))!;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('wp-loop-');
    clone = '${tmp.path}/clone';
    Directory(clone).createSync();
    git(['init', '-q'], clone);
    File('$clone/CLAUDE.md').writeAsStringSync('# Notes\n## Checks\n```\ntest -f fixed.txt\n```\n');
    File('$clone/queue.ts').writeAsStringSync('export const queue = [];\n');
    git(['add', '.'], clone);
    git(['commit', '-q', '-m', 'init'], clone);
    workspace = GitAgentWorkspace(
      clonePath: (r) async => r.fullName == repo.fullName ? clone : null,
      checks: ChecksRunner(
        governor: ResourceGovernor(
          concurrency: () => 1,
          pauseLowRam: () => false,
          pauseOnBattery: () => false,
        ),
      ),
      root: '${tmp.path}/worktrees',
    );
    runs = FakeAgentRunRepo(runs: const []);
    chats = FakeAgentChatRepo(threads: const [], messages: const []);
    lessonStore = FakeLessonStore(lessons: const [], clock: () => at);
    publisher = FakeAgentPublisher();
    notified = [];
    custom = [];
    settings = const ProjectAgentSettings(autoPick: true);
    review = 'VERDICT: APPROVE\nClean and small.';
    local = FakeLocalModel(
      isAvailable: true,
      reply: (p) => p.system.contains('triaging')
          ? const {'role': 'dev', 'size': 'S', 'ui': false}
          : const {
              'rule': 'Create fixed.txt in the queue change before running the checks',
              'tags': ['queue', 'checks'],
            },
    );
    // First try: changes the code but forgets fixed.txt; the fix adds it.
    coder = (dir, inv) {
      File('$dir/queue.ts').writeAsStringSync('export const queue = [1];\n');
      if (inv.resumeSessionId != null) File('$dir/fixed.txt').writeAsStringSync('ok\n');
    };
    runtime = FakeAgentRuntime();
    runtime.script = (inv) {
      if (inv.step == WorkflowStep.code && inv.workingDirectory != null) coder(inv.workingDirectory!, inv);
      final text = switch (inv.step) {
        WorkflowStep.plan => '1. Add the job to the queue.\n2. Test it.',
        WorkflowStep.code => 'Added the job to the queue.',
        WorkflowStep.qa => 'QA: the queue test passes.',
        WorkflowStep.review => review,
        _ => 'Done',
      };
      return [
        RunResult(
          text: text,
          sessionId: inv.resumeSessionId ?? 'sess-${inv.step.name}-${runtime.invocations.length}',
          usage: const TokenUsage(input: 1000, output: 200),
        ),
      ];
    };
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('spec → triage → plan gate → code → checks fail once → fix → QA → review → PR "Closes #n"; the card follows', () async {
    board = TestBoard([issue(62, 'Queue retry job')]);
    final loop = scheduler();
    await loop.drain();

    const id = 'run-nestofar-62';
    var run = (await runs.byId(id))!;
    expect((run.step, run.status, run.gate), (WorkflowStep.plan, AgentRunStatus.waiting, Gate.plan));
    expect(run.roleId, 'dev', reason: 'triaged on the local model');
    expect(local.prompts.first.user, contains('Queue retry job'));
    expect(board.columnOf(62), inProgress.id);
    expect(notified.map((n) => n.title), contains(contains('plan')));
    final thread = (await chats.watchThreads(projectId: project).first).single;
    expect(thread.runId, id);

    run = await approve(loop, id, Gate.plan);
    expect((run.step, run.status, run.gate), (WorkflowStep.prOpen, AgentRunStatus.waiting, Gate.merge));
    expect(run.prNumber, 100);
    expect(run.branch, 'agent/62-queue-retry-job');

    // The code step ran twice: once fresh, once resumed to fix the checks.
    final steps = runtime.invocations.map((i) => (i.step, i.resumeSessionId != null)).toList();
    expect(steps, [
      (WorkflowStep.plan, false),
      (WorkflowStep.code, false),
      (WorkflowStep.code, true),
      (WorkflowStep.qa, false),
      (WorkflowStep.review, false),
    ]);
    final code = runtime.invocations[1];
    expect(code.workingDirectory, '${tmp.path}/worktrees/nestofar/agent-62-queue-retry-job');
    expect(code.prompt, contains('Add the job to the queue'));
    // The planner and the reviewer read the same checkout.
    expect(runtime.invocations.map((i) => i.workingDirectory).toSet(), {code.workingDirectory});
    // The reviewer sees the diff, never the coder's transcript.
    final reviewInv = runtime.invocations.last;
    expect(reviewInv.prompt, contains('export const queue = [1];'));
    expect(reviewInv.prompt, contains('VERDICT'));

    final pr = publisher.opened.single;
    expect(pr.body, startsWith('Closes #62'));
    expect(pr.body, contains('Add the job to the queue'));
    expect(pr.worktree.branch, 'agent/62-queue-retry-job');
    expect(board.columnOf(62), inReview.id);

    // The fixed check failure became a lesson.
    expect(lessonStore.all.single.rule, contains('fixed.txt'));
    final events = (await chats.watchMessages(thread.id).first).map((m) => m.text).toList();
    expect(events, contains('Picked #62 from Backlog'));
    expect(events, contains(startsWith('Lesson saved:')));
    expect(events, contains('PR #100 is ready: review and merge it'));

    // Agents never merge on their own; the user's approval does.
    expect(publisher.merged, isEmpty);
    run = await approve(loop, id, Gate.merge);
    expect(publisher.merged.single, (repo, 100));
    expect(run.status, AgentRunStatus.done);
    expect(Directory(code.workingDirectory!).existsSync(), isFalse, reason: 'the worktree is removed');
    loop.dispose();
  });

  test('auto-pick off: nothing is picked; a manual assign starts the same flow', () async {
    settings = const ProjectAgentSettings();
    board = TestBoard([issue(62, 'Queue retry job')]);
    final loop = scheduler();
    await loop.drain();
    expect(await runs.watchActive().first, isEmpty);
    expect(runtime.invocations, isEmpty);

    // What AgentActions.assign does: a run for the role, then a poke.
    final run = engine.startFromIssue(
      id: 'run-nestofar-62',
      projectId: project,
      title: 'Queue retry job',
      issueNumber: 62,
      itemId: 'item-62',
      roleId: 'dev',
      settings: settings,
      now: at,
    );
    await runs.save(run);
    loop.poke();
    await loop.drain();
    final after = (await runs.byId(run.id))!;
    expect((after.step, after.status, after.gate), (WorkflowStep.plan, AgentRunStatus.waiting, Gate.plan));
    expect(local.prompts, isEmpty, reason: 'no triage for an assigned issue');
  });

  test('turning auto-pick on starts runs waiting for an agent, but not finished cards', () async {
    const done = BoardColumn(id: 'col-done', name: 'Done', position: 5);
    board = TestBoard([
      issue(7, 'Waiting in Ready', column: ready.id),
      issue(8, 'Already done', column: done.id),
    ]);
    board.board.value = Board(
      projectId: project,
      title: 'Nestofar',
      repo: repo,
      columns: [...board.board.value.columns, done],
      items: board.board.value.items,
    );
    for (final n in [7, 8]) {
      await runs.save(
        engine.startFromIssue(
          id: 'run-req-$n',
          projectId: project,
          title: 'Run $n',
          issueNumber: n,
          itemId: 'item-$n',
          settings: const ProjectAgentSettings(),
          now: at,
        ),
      );
    }
    final loop = scheduler();
    await loop.drain();

    final started = (await runs.byId('run-req-7'))!;
    expect(
      (started.step, started.status, started.gate),
      (WorkflowStep.plan, AgentRunStatus.waiting, Gate.plan),
    );
    expect((await runs.byId('run-req-8'))!.status, AgentRunStatus.unassigned);
    loop.dispose();
  });

  test('only labelled issues in Backlog are picked', () async {
    board = TestBoard([
      issue(1, 'No label', labels: const []),
      issue(2, 'Some other label', labels: const ['bug']),
      issue(3, 'Approved but in Ready', column: ready.id),
      issue(4, 'Approved spec', labels: const ['spec:approved']),
    ]);
    final loop = scheduler();
    await loop.drain();
    final picked = (await runs.watchActive().first).map((r) => r.issueNumber);
    expect(picked, [4]);
  });

  test(
    'blocked after 2 tries and the stronger model: a lesson, injected into the next matching run',
    () async {
      settings = const ProjectAgentSettings(autoPick: true, gates: GateSettings(plan: false));
      coder = (dir, inv) => File('$dir/queue.ts').writeAsStringSync('export const queue = [2];\n');
      board = TestBoard([issue(62, 'Queue retry job')]);
      final loop = scheduler();
      await loop.drain();

      final run = (await runs.byId('run-nestofar-62'))!;
      expect(run.status, AgentRunStatus.blocked);
      expect(run.blockedReason, startsWith('Checks still fail'));
      final codes = runtime.invocations.where((i) => i.step == WorkflowStep.code).map((i) => i.model);
      expect(codes, [ModelTier.sonnet, ModelTier.sonnet, ModelTier.opus]);
      expect(board.columnOf(62), blocked.id);
      expect(notified.map((n) => n.title), contains('“Queue retry job” is blocked: ${run.blockedReason}'));
      final lesson = lessonStore.all.single;
      expect((lesson.roleId, lesson.projectId, lesson.source), ('dev', project, LessonSource.failedChecks));

      // The next run on a matching issue gets the lesson in its prompt.
      coder = (dir, inv) => File('$dir/fixed.txt').writeAsStringSync('ok\n');
      final b = board.board.value;
      board.board.value = Board(
        projectId: project,
        title: b.title,
        repo: repo,
        columns: b.columns,
        items: [...b.items, issue(63, 'Queue checks for retries')],
      );
      final before = runtime.invocations.length;
      await loop.drain();
      final next = runtime.invocations.skip(before).firstWhere((i) => i.step == WorkflowStep.code);
      expect(next.runId, 'run-nestofar-63');
      expect(next.prompt, contains(lesson.rule));
      final lessonLines = next.prompt.split('\n').where((l) => l.startsWith('- ') && l.contains('fixed.txt'));
      expect(lessonLines.length, lessThanOrEqualTo(kMaxLessons));
    },
  );

  test('going over the task budget pauses at the budget gate and notifies', () async {
    settings = const ProjectAgentSettings(
      autoPick: true,
      gates: GateSettings(plan: false),
      budget: TokenBudget(perTask: 1000),
    );
    board = TestBoard([issue(62, 'Queue retry job')]);
    final loop = scheduler();
    await loop.drain();
    final run = (await runs.byId('run-nestofar-62'))!;
    expect((run.status, run.gate), (AgentRunStatus.waiting, Gate.budget));
    expect(runtime.invocations.map((i) => i.step), [WorkflowStep.plan], reason: 'nothing runs past the cap');
    expect(notified.map((n) => n.title), contains('“Queue retry job” used its token budget'));
    final thread = (await chats.watchThreads(projectId: project).first).single;
    expect(thread.needsYou, isTrue);
  });

  test('a custom role can be assigned and codes with its own prompt and tools', () async {
    settings = const ProjectAgentSettings(gates: GateSettings(plan: false));
    final role = (buildCustomRole(
      name: 'Queue specialist',
      color: 0xFF5EC8E5,
      accessory: AvatarAccessory.gear,
      prompt: 'You own job queues. Keep jobs idempotent.',
      tools: const ['Read', 'Edit'],
      model: ModelTier.haiku,
    ) as Ok<AgentRole, String>).value;
    custom = [role];
    coder = (dir, inv) => File('$dir/fixed.txt').writeAsStringSync('ok\n');
    board = TestBoard([issue(62, 'Queue retry job')]);
    final loop = scheduler();
    await runs.save(
      engine.startFromIssue(
        id: 'run-nestofar-62',
        projectId: project,
        title: 'Queue retry job',
        issueNumber: 62,
        itemId: 'item-62',
        roleId: role.id,
        settings: settings,
        now: at,
      ),
    );
    await loop.drain();
    final code = runtime.invocations.firstWhere((i) => i.step == WorkflowStep.code);
    expect(code.roleId, 'queue-specialist');
    expect(code.model, ModelTier.haiku);
    expect(code.systemPrefix, contains('Keep jobs idempotent.'));
    expect(code.allowedTools, containsAll(['Read', 'Edit', 'Bash(test -f:*)']));
    expect(code.allowedTools, isNot(contains('Write')));
    expect((await runs.byId('run-nestofar-62'))!.gate, Gate.merge);
  });
}
