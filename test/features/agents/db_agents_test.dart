import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/agents/data/agent_recovery.dart';
import 'package:workpulse/features/agents/data/db_agent_chat_repo.dart';
import 'package:workpulse/features/agents/data/db_agent_run_repo.dart';
import 'package:workpulse/features/agents/data/db_lesson_store.dart';
import 'package:workpulse_core/workpulse_core.dart';

const repo = RepoRef('alfinjiji', 'nestofar');

AgentRun run(
  String id, {
  AgentRunStatus status = AgentRunStatus.queued,
  int tokens = 0,
  String projectId = 'nestofar',
  String? branch,
  String? sessionId,
}) => AgentRun(
  id: id,
  projectId: projectId,
  title: 'Task $id',
  roleId: 'dev',
  step: WorkflowStep.code,
  status: status,
  repo: repo,
  issueNumber: 62,
  branch: branch,
  sessionId: sessionId,
  usage: TokenUsage(input: tokens),
  createdAt: DateTime(2026, 12, 12, 9),
  updatedAt: DateTime(2026, 12, 12, 9),
);

void main() {
  late AppDatabase db;
  var now = DateTime(2026, 12, 12, 10);
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 12, 10);
  });
  tearDown(() => db.close());

  test('a v12 database gains the agent tables and the FTS5 index, and keeps its data', () async {
    final dir = await Directory.systemTemp.createTemp('wp-db-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/workpulse.sqlite');
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

    // What a v12 install has on disk: everything but the agent tables.
    final v12 = AppDatabase(NativeDatabase(file));
    await v12.setSetting('theme', 'dark');
    for (final t in [
      'agent_messages',
      'agent_threads',
      'agent_run_events',
      'agent_runs',
      'token_ledger',
      'lessons',
    ]) {
      await v12.customStatement('DROP TABLE $t');
    }
    await v12.customStatement('DROP TABLE lessons_fts');
    await v12.customStatement('PRAGMA user_version = 12');
    await v12.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(await upgraded.getSetting('theme'), 'dark');
    expect(
      (await upgraded.customSelect('PRAGMA user_version').getSingle()).data.values.single,
      upgraded.schemaVersion,
    );
    final tables = await upgraded
        .customSelect("SELECT name FROM sqlite_master WHERE type IN ('table', 'index')")
        .get();
    expect(
      tables.map((r) => r.data['name']),
      containsAll([
        'agent_runs',
        'agent_run_events',
        'agent_threads',
        'agent_messages',
        'token_ledger',
        'lessons',
        'lessons_fts',
        'agent_runs_project_status',
        'token_ledger_project_day',
      ]),
    );
    // And it works.
    final store = DbLessonStore(upgraded);
    await store.upsert(Seed.lessons().first);
    expect(await store.search(['schemaVersion']), hasLength(1));
  });

  group('DbAgentRunRepo', () {
    test('saves runs, watches the active ones, and books tokens per day once', () async {
      final repo = DbAgentRunRepo(db, clock: () => now);
      await repo.save(run('a', tokens: 1000));
      await repo.save(run('b', status: AgentRunStatus.done, tokens: 500));
      await repo.save(run('c', projectId: 'other', tokens: 7));
      expect((await repo.watchActive(projectId: 'nestofar').first).map((r) => r.id), ['a']);
      expect(await repo.byId('b'), run('b', status: AgentRunStatus.done, tokens: 500));

      // Saving again with more tokens books only the difference.
      await repo.save(run('a', tokens: 1600));
      await repo.save(run('a', tokens: 1600));
      expect(await repo.usedOn('nestofar', now), 2100);
      // The next day starts at zero; new tokens go on the new day.
      now = DateTime(2026, 12, 13, 8);
      expect(await repo.usedOn('nestofar', now), 0);
      await repo.save(run('a', tokens: 2000));
      expect(await repo.usedOn('nestofar', now), 400);
      expect(await repo.usedOn('nestofar', DateTime(2026, 12, 12)), 2100);
    });

    test('the run log keeps the newest lines', () async {
      final repo = DbAgentRunRepo(db, clock: () => now);
      for (var i = 0; i < kKeepRunLogLines + 5; i++) {
        await repo.log('a', i.isEven ? RunLogKind.tool : RunLogKind.text, 'line $i');
      }
      final lines = await repo.watchLog('a').first;
      expect(lines, hasLength(kKeepRunLogLines));
      expect(lines.first.body, 'line 5');
      expect((lines.last.kind, lines.last.body), (RunLogKind.tool, 'line ${kKeepRunLogLines + 4}'));
    });
  });

  group('DbAgentChatRepo', () {
    final at = DateTime(2026, 12, 12, 9);
    AgentMessage msg(String id, String from, {MessageKind kind = MessageKind.text, int min = 0}) =>
        AgentMessage(
          id: id,
          threadId: 't',
          from: from,
          text: 'hi $id',
          kind: kind,
          createdAt: at.add(Duration(minutes: min)),
        );

    test('threads and messages persist; agents that speak join the thread', () async {
      final chats = DbAgentChatRepo(db);
      final thread = AgentThread(
        id: 't',
        projectId: 'nestofar',
        kind: ThreadKind.task,
        title: 'QR code',
        runId: 'run-64',
        issueNumber: 64,
        needsYou: true,
        updatedAt: at,
      );
      await chats.createThread(thread);
      expect(await chats.createThread(thread), isA<Err<Object?, Object?>>());
      await chats.post(msg('m1', kUserAuthor, min: 1));
      await chats.post(msg('m2', 'architect', min: 2));
      await chats.post(msg('m3', 'principal', kind: MessageKind.event, min: 3));
      expect((await chats.watchMessages('t').first).map((m) => m.id), ['m1', 'm2', 'm3']);
      var t = (await chats.watchThreads().first).single;
      expect(t.participants, ['architect']);
      expect(t.updatedAt, at.add(const Duration(minutes: 3)));
      await chats.markSeen('t');
      t = (await chats.watchThreads(projectId: 'nestofar').first).single;
      expect((t.needsYou, t.runId, t.issueNumber), (false, 'run-64', 64));
      expect(await chats.post(msg('x', 'dev').copyWithThread('nope')), isA<Err<Object?, Object?>>());
    });
  });

  group('DbLessonStore (FTS5)', () {
    test('search ranks lessons by BM25 over rule and tags', () async {
      final store = DbLessonStore(db, clock: () => now);
      for (final l in Seed.lessons()) {
        await store.upsert(l);
        if (l.status != LessonStatus.active) await store.setStatus(l.id, l.status);
      }
      final scores = await store.search(['drift migration schema']);
      expect(scores.keys, contains('lesson-1'));
      final relevant = await store.relevant(
        const LessonQuery(projectId: 'nestofar', roleId: 'dev', terms: ['Add a drift table and migration']),
      );
      // Pinned first, then the drift lesson.
      expect(relevant.first.status, LessonStatus.pinned);
      expect(relevant.map((l) => l.id), contains('lesson-1'));
      expect(relevant.length, lessThanOrEqualTo(kMaxLessons));
    });

    test('archived lessons are never used; repeats count as hits and promote across projects', () async {
      final store = DbLessonStore(db, clock: () => now);
      Lesson lesson(String project) => Lesson(
        id: '',
        projectId: project,
        roleId: 'dev',
        rule: 'Run dart format before committing.',
        source: LessonSource.failedChecks,
        evidence: 'checks',
        createdAt: now,
      );
      final first = (await store.upsert(lesson('a')) as Ok<Lesson, AppFailure>).value;
      await store.upsert(lesson('a'));
      final third = (await store.upsert(lesson('b')) as Ok<Lesson, AppFailure>).value;
      expect(third.id, first.id);
      expect(third.hits, 3);
      expect(third.projectId, isNull, reason: 'promoted: 3 hits in 2 projects');
      expect(await store.watch(projectId: 'zzz').first, hasLength(1));

      const q = LessonQuery(projectId: 'zzz', roleId: 'dev', terms: ['format']);
      expect((await store.relevant(q)).single.id, first.id);
      await store.setStatus(first.id, LessonStatus.archived);
      expect(await store.relevant(q), isEmpty);
      await store.edit(first.id, 'Always run dart format.');
      expect((await store.watch().first).single.userEdited, isTrue);
    });
  });

  group('restart', () {
    test('a mid-step run is queued to resume its session, or blocked when its worktree is gone', () async {
      final repo = DbAgentRunRepo(db, clock: () => now);
      await repo.save(run('alive', status: AgentRunStatus.running, branch: 'agent/62-a', sessionId: 's1'));
      await repo.save(run('gone', status: AgentRunStatus.running, branch: 'agent/62-b', sessionId: 's2'));
      await repo.save(run('waiting', status: AgentRunStatus.waiting));

      final changed = await recoverAgentRuns(
        runs: repo,
        engine: const WorkflowEngine(),
        worktreeExists: (r) => r.branch == 'agent/62-a',
        clock: () => now,
      );
      expect(changed, 2);
      final alive = (await repo.byId('alive'))!;
      expect((alive.status, alive.resumeSession), (AgentRunStatus.queued, true));
      expect(const WorkflowEngine().planFor(alive).resumeSessionId, 's1');
      final gone = (await repo.byId('gone'))!;
      expect(gone.status, AgentRunStatus.blocked);
      expect(gone.blockedReason, contains('worktree'));
      expect((await repo.byId('waiting'))!.status, AgentRunStatus.waiting);
    });
  });
}

extension on AgentMessage {
  AgentMessage copyWithThread(String threadId) =>
      AgentMessage(id: id, threadId: threadId, from: from, text: text, createdAt: createdAt);
}
