import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final now = DateTime(2026, 12, 1, 9);

  group('models JSON', () {
    test('AgentRun round-trips', () {
      for (final r in Seed.agentRuns()) {
        final back = AgentRun.fromJson(r.toJson());
        expect(back, r, reason: r.id);
        expect(back.handoffs, r.handoffs);
      }
    });

    test('AgentRun.fromJson needs the identifying fields', () {
      expect(() => AgentRun.fromJson(const {'id': 'x'}), throwsFormatException);
    });

    test('AgentRole, Lesson and AgentMessage round-trip', () {
      for (final role in builtInRoles) {
        final back = AgentRole.fromJson(role.toJson());
        expect(
          (back.id, back.color, back.accessory, back.defaultModel),
          (role.id, role.color, role.accessory, role.defaultModel),
        );
        expect(back.allowedTools, role.allowedTools);
      }
      expect(() => AgentRole.fromJson(const {}), throwsFormatException);
      for (final l in Seed.lessons()) {
        expect(Lesson.fromJson(l.toJson()), l, reason: l.id);
      }
      for (final m in Seed.agentMessages()) {
        final back = AgentMessage.fromJson(m.toJson());
        expect(
          (back.id, back.from, back.kind, back.handoff, back.text),
          (m.id, m.from, m.kind, m.handoff, m.text),
        );
      }
    });

    test('settings are lenient', () {
      final s = ProjectAgentSettings.fromJson(const {'autoPick': true, 'budget': 'junk'});
      expect(s.autoPick, isTrue);
      expect(s.budget.perTask, const TokenBudget().perTask);
      expect(s.gates.spec, isTrue);
      expect(ProjectAgentSettings.fromJson(s.toJson()).autoPick, isTrue);
    });
  });

  group('Seed (agents)', () {
    test('runs cover coding, blocked, plan gate and merge gate', () {
      final runs = {for (final r in Seed.agentRuns()) r.issueNumber: r};
      expect(runs[88]!.status, AgentRunStatus.running);
      expect(runs[90]!.status, AgentRunStatus.blocked);
      expect((runs[91]!.status, runs[91]!.gate), (AgentRunStatus.waiting, Gate.plan));
      expect((runs[84]!.gate, runs[84]!.prNumber), (Gate.merge, 89));
      for (final r in runs.values) {
        expect(Seed.projectById(r.projectId), isNotNull);
        expect(roleById(r.roleId), isNotNull);
      }
    });

    test('every message belongs to a seeded thread', () {
      final ids = Seed.agentThreads().map((t) => t.id).toSet();
      expect(Seed.agentMessages().every((m) => ids.contains(m.threadId)), isTrue);
    });
  });

  group('fakes', () {
    test('runtime streams events and a result; detect reports a missing CLI', () async {
      final rt = FakeAgentRuntime();
      const inv = AgentInvocation(
        runId: 'r',
        step: WorkflowStep.code,
        roleId: 'dev',
        model: ModelTier.sonnet,
        systemPrefix: 'p',
        prompt: 'q',
        allowedTools: ['Read'],
        maxTurns: 5,
      );
      final events = await rt.run(inv).toList();
      expect(events.last, isA<RunResult>());
      expect(rt.invocations.single.runId, 'r');
      expect((await rt.detect()).isOk, isTrue);
      rt.installed = false;
      expect((await rt.detect()).isOk, isFalse);
    });

    test('local model is off by default', () async {
      final m = FakeLocalModel();
      expect(await m.available(), isFalse);
      expect((await m.json(const LocalPrompt(system: 's', user: 'u'))).isOk, isFalse);
      m
        ..isAvailable = true
        ..reply = (_) => {'role': 'dev'};
      expect((await m.json(const LocalPrompt(system: 's', user: 'u'))).valueOrNull, {'role': 'dev'});
    });

    test('lesson store counts repeat mistakes and promotes them', () async {
      final store = FakeLessonStore(lessons: const [], clock: () => now);
      Lesson l(String project) => Lesson(
        id: '',
        projectId: project,
        roleId: 'dev',
        rule: 'Run build_runner after changing a drift table.',
        source: LessonSource.failedChecks,
        evidence: 'checks',
        createdAt: now,
      );
      await store.upsert(l('p'));
      await store.upsert(l('p'));
      final third = await store.upsert(l('q'));
      expect(store.all, hasLength(1));
      expect(third.valueOrNull!.hits, 3);
      expect(third.valueOrNull!.projectId, isNull, reason: 'promoted to global');

      final found = await store.relevant(const LessonQuery(projectId: 'z', roleId: 'dev', terms: ['drift']));
      expect(found, hasLength(1));
      await store.setStatus(store.all.single.id, LessonStatus.archived);
      expect(
        await store.relevant(const LessonQuery(projectId: 'z', roleId: 'dev', terms: ['drift'])),
        isEmpty,
      );
      await store.edit(store.all.single.id, 'Edited rule');
      expect(store.all.single.userEdited, isTrue);
    });

    test('run repo hides finished runs and sums today', () async {
      final repo = FakeAgentRunRepo();
      final active = await repo.watchActive(projectId: 'nestofar').first;
      expect(active, hasLength(4));
      await repo.save(active.first.copyWith(status: AgentRunStatus.done));
      expect(await repo.watchActive().first, hasLength(3));
      expect(await repo.usedOn('nestofar', Seed.now), greaterThan(0));
      repo.failWrites = true;
      expect((await repo.save(active.first)).isOk, isFalse);
    });

    test('workspace returns queued check reports, then passes', () async {
      final ws = FakeAgentWorkspace()
        ..checkResults.add(const CheckReport(passed: false, failures: ['x'], diffLines: 3));
      final wt = (await ws.open(const RepoRef('o', 'r'), 'agent/1-x')).valueOrNull!;
      expect(wt.path, contains('agent/1-x'));
      expect((await ws.runChecks(wt)).valueOrNull!.passed, isFalse);
      expect((await ws.runChecks(wt)).valueOrNull!.passed, isTrue);
      await ws.remove(wt);
      expect(ws.opened, isEmpty);
    });

    test('chat repo posts messages and tracks participants', () async {
      final chat = FakeAgentChatRepo();
      final before = await chat.watchMessages('thread-88').first;
      final r = await chat.post(
        AgentMessage(id: 'n1', threadId: 'thread-88', from: 'qa', text: 'Tests added', createdAt: Seed.now),
      );
      expect(r.isOk, isTrue);
      expect(await chat.watchMessages('thread-88').first, hasLength(before.length + 1));
      final threads = await chat.watchThreads(projectId: 'nestofar').first;
      expect(threads.firstWhere((t) => t.id == 'thread-88').participants, contains('qa'));
      expect(
        (await chat.post(AgentMessage(id: 'n2', threadId: 'nope', from: 'qa', text: '', createdAt: now)))
            .isOk,
        isFalse,
      );
      await chat.markSeen('thread-91');
      final after = await chat.watchThreads().first;
      expect(after.firstWhere((t) => t.id == 'thread-91').needsYou, isFalse);
    });
  });
}
