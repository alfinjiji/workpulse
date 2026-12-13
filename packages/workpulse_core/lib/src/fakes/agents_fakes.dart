import 'dart:async';

import '../agents/lesson_ranker.dart';
import '../agents/workflow_engine.dart';
import '../failures.dart';
import '../models/agents.dart';
import '../models/github.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'seed.dart';
import 'value_stream.dart';

// In-memory agent ports (#92), seeded from [Seed], for the screens (#93) and
// widget tests until the real adapters land (#94).

/// Scripted [AgentRuntime]: every run streams a little text and then a
/// successful [RunResult], unless [script] says otherwise.
class FakeAgentRuntime implements AgentRuntime {
  FakeAgentRuntime({this.latency = Duration.zero, this.installed = true, this.script});

  final Duration latency;

  /// When false, [detect] reports that `claude` is missing.
  bool installed;

  /// The events for an invocation; null uses [defaultEvents].
  List<RunEvent> Function(AgentInvocation invocation)? script;

  /// Every invocation, in order.
  final invocations = <AgentInvocation>[];
  final cancelled = <String>[];
  var _sessions = 0;

  static const usage = TokenUsage(input: 1200, output: 300, cacheRead: 4000);

  final _specTurns = <String, int>{};

  List<RunEvent> defaultEvents(AgentInvocation inv) => [
    RunText('Working on ${inv.step.name}…'),
    const RunToolUse('Read', summary: 'lib/main.dart'),
    const RunUsage(usage),
    RunResult(
      text: inv.step == WorkflowStep.spec ? _specReply(inv) : 'Done: ${inv.step.name}',
      sessionId: inv.resumeSessionId ?? 'fake-session-${++_sessions}',
      usage: usage,
    ),
  ];

  /// The requirement engineer on fakes: questions with a first draft, then a
  /// complete spec titled after the user's first message.
  String _specReply(AgentInvocation inv) {
    final turn = _specTurns[inv.runId] = (_specTurns[inv.runId] ?? 0) + 1;
    final first = RegExp(r'^User: (.+)$', multiLine: true).firstMatch(inv.prompt)?.group(1)?.trim();
    final title = first == null || first.isEmpty
        ? 'New feature'
        : first.length > 60
        ? '${first.substring(0, 60).trimRight()}…'
        : first;
    final draft =
        '# $title\n'
        '## Story\nAs a user, I can $title, so my work goes faster.\n'
        '## Acceptance criteria\n- Works from the main screen\n- Shows a clear error when it fails\n';
    if (turn == 1) {
      return 'Good starting point. Two questions so the spec is precise:\n'
          '1. Who can use it?\n   - Everyone\n   - Admins only\n'
          '2. How big is it?\n   - Small (S)\n   - Medium (M)\n   - Large (L)\n\n'
          '$draft'
          '## Open\n- Who can use it?\n- How big is it?';
    }
    return 'That answers it.\n\n'
        '$draft'
        '- Covered by tests\n'
        '## Out of scope\n- Mobile layout\n'
        '## Open\n'
        '## Details\nSize: M\nLabels: feature';
  }

  @override
  Future<AppResult<CliInfo>> detect() async {
    await Future<void>.delayed(latency);
    if (!installed) return const Err(NotFoundFailure('claude'));
    return const Ok(CliInfo(path: '/usr/local/bin/claude', version: '2.1.0 (Claude Code)', signedIn: true));
  }

  @override
  Stream<RunEvent> run(AgentInvocation invocation) async* {
    invocations.add(invocation);
    await Future<void>.delayed(latency);
    for (final e in (script ?? defaultEvents)(invocation)) {
      if (cancelled.contains(invocation.runId)) {
        yield const RunError('Cancelled');
        return;
      }
      yield e;
    }
  }

  @override
  Future<void> cancel(String runId) async => cancelled.add(runId);
}

/// [LocalModel] that answers with [reply], or is off.
class FakeLocalModel implements LocalModel {
  FakeLocalModel({this.isAvailable = false, this.reply});

  bool isAvailable;
  Map<String, Object?> Function(LocalPrompt prompt)? reply;
  final prompts = <LocalPrompt>[];

  @override
  Future<bool> available() async => isAvailable;

  @override
  Future<AppResult<Map<String, Object?>>> json(LocalPrompt prompt) async {
    prompts.add(prompt);
    if (!isAvailable) return const Err(NotFoundFailure('ollama'));
    return Ok(reply?.call(prompt) ?? const {});
  }
}

/// In-memory [LessonStore] ranked with [rankLessons] on keywords.
class FakeLessonStore implements LessonStore {
  FakeLessonStore({List<Lesson>? lessons, DateTime Function()? clock, this.latency = Duration.zero})
    : _lessons = ValueStream(lessons ?? Seed.lessons()),
      _clock = clock ?? DateTime.now;

  final ValueStream<List<Lesson>> _lessons;
  final DateTime Function() _clock;
  final Duration latency;
  bool failWrites = false;
  var _nextId = 100;

  List<Lesson> get all => _lessons.value;

  @override
  Future<List<Lesson>> relevant(
    LessonQuery query, {
    int limit = kMaxLessons,
    int maxTokens = kMaxLessonTokens,
  }) async {
    await Future<void>.delayed(latency);
    return rankLessons(_lessons.value, query, now: _clock(), limit: limit, maxTokens: maxTokens);
  }

  @override
  Future<AppResult<Lesson>> upsert(Lesson lesson) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    // The same rule in any project counts as a hit, so repeats across
    // projects can promote it to a global lesson.
    final rule = clampRule(lesson.rule);
    final key = rule.toLowerCase();
    final same = _lessons.value
        .where((l) => l.rule.toLowerCase() == key && l.roleId == lesson.roleId)
        .firstOrNull;
    final now = _clock();
    if (same != null) {
      var hit = same.copyWith(
        hits: same.hits + 1,
        hitProjects: {...same.hitProjects, ?lesson.projectId},
        lastUsedAt: now,
      );
      if (shouldPromote(hit)) hit = hit.copyWith(clearProject: true);
      _replace(hit);
      return Ok(hit);
    }
    final added = Lesson(
      id: lesson.id.isEmpty ? 'lesson-${_nextId++}' : lesson.id,
      projectId: lesson.projectId,
      roleId: lesson.roleId,
      tags: lesson.tags,
      rule: rule,
      source: lesson.source,
      evidence: lesson.evidence,
      hitProjects: {?lesson.projectId},
      createdAt: now,
      lastUsedAt: now,
    );
    _lessons.value = [..._lessons.value, added];
    return Ok(added);
  }

  void _replace(Lesson lesson) =>
      _lessons.value = [for (final l in _lessons.value) l.id == lesson.id ? lesson : l];

  Lesson? _byId(String id) => _lessons.value.where((l) => l.id == id).firstOrNull;

  @override
  Future<AppResult<void>> setStatus(String id, LessonStatus status) async {
    await Future<void>.delayed(latency);
    final l = _byId(id);
    if (l == null) return Err(NotFoundFailure('lesson $id'));
    _replace(l.copyWith(status: status));
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> edit(String id, String rule) async {
    await Future<void>.delayed(latency);
    final l = _byId(id);
    if (l == null) return Err(NotFoundFailure('lesson $id'));
    _replace(l.copyWith(rule: clampRule(rule), userEdited: true));
    return const Ok(null);
  }

  @override
  Stream<List<Lesson>> watch({String? projectId}) => _lessons.stream.map(
    (all) => projectId == null
        ? all
        : [
            for (final l in all)
              if (l.projectId == null || l.projectId == projectId) l,
          ],
  );
}

/// In-memory [AgentRunRepo] seeded with [Seed.agentRuns].
class FakeAgentRunRepo implements AgentRunRepo {
  FakeAgentRunRepo({List<AgentRun>? runs, this.latency = Duration.zero})
    : _runs = ValueStream(runs ?? Seed.agentRuns());

  final ValueStream<List<AgentRun>> _runs;
  final Duration latency;
  bool failWrites = false;

  List<AgentRun> get all => _runs.value;

  @override
  Stream<List<AgentRun>> watchActive({String? projectId}) => _runs.stream.map(
    (all) => [
      for (final r in all)
        if (!r.status.isTerminal && (projectId == null || r.projectId == projectId)) r,
    ],
  );

  @override
  Future<AgentRun?> byId(String id) async {
    await Future<void>.delayed(latency);
    return _runs.value.where((r) => r.id == id).firstOrNull;
  }

  @override
  Future<AppResult<void>> save(AgentRun run) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    final exists = _runs.value.any((r) => r.id == run.id);
    _runs.value = exists ? [for (final r in _runs.value) r.id == run.id ? run : r] : [..._runs.value, run];
    return const Ok(null);
  }

  @override
  Future<int> usedOn(String projectId, DateTime day) async {
    await Future<void>.delayed(latency);
    bool sameDay(DateTime d) => d.year == day.year && d.month == day.month && d.day == day.day;
    return _runs.value
        .where((r) => r.projectId == projectId && sameDay(r.updatedAt.toLocal()))
        .fold<int>(0, (sum, r) => sum + r.usage.weighted);
  }

  final _logs = <String, ValueStream<List<RunLogLine>>>{};
  ValueStream<List<RunLogLine>> _logOf(String runId) =>
      _logs.putIfAbsent(runId, () => ValueStream(Seed.agentRunLog(runId)));

  @override
  Future<void> log(String runId, RunLogKind kind, String body) async {
    final s = _logOf(runId);
    final next = [...s.value, RunLogLine(kind: kind, body: body, at: DateTime.now())];
    s.value = next.length > kKeepRunLogLines ? next.sublist(next.length - kKeepRunLogLines) : next;
  }

  @override
  Stream<List<RunLogLine>> watchLog(String runId) => _logOf(runId).stream;
}

/// [AgentWorkspace] without git: worktrees are paths, checks pass unless
/// [checkResults] holds queued reports.
class FakeAgentWorkspace implements AgentWorkspace {
  FakeAgentWorkspace({this.latency = Duration.zero});

  final Duration latency;
  bool failWrites = false;

  /// Reports returned by [runChecks], in order; a pass when empty.
  final checkResults = <CheckReport>[];
  final opened = <Worktree>[];

  @override
  Future<AppResult<Worktree>> open(RepoRef repo, String branch) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(UnknownFailure('git worktree add failed'));
    final wt = Worktree(repo: repo, path: '/tmp/workpulse/worktrees/${repo.name}/$branch', branch: branch);
    opened.add(wt);
    return Ok(wt);
  }

  @override
  Future<AppResult<CheckReport>> runChecks(Worktree worktree) async {
    await Future<void>.delayed(latency);
    if (checkResults.isNotEmpty) return Ok(checkResults.removeAt(0));
    return const Ok(CheckReport(passed: true, failures: [], diffLines: 42));
  }

  /// What [diff] returns.
  String diffText =
      'diff --git a/lib/face_queue.ts b/lib/face_queue.ts\n+export const faceQueue = thumbnailQueue.fork();\n';

  @override
  Future<AppResult<String>> diff(Worktree worktree, {int maxChars = 6000}) async {
    await Future<void>.delayed(latency);
    return Ok(diffText.length > maxChars ? diffText.substring(0, maxChars) : diffText);
  }

  @override
  Future<AppResult<void>> remove(Worktree worktree) async {
    await Future<void>.delayed(latency);
    opened.removeWhere((w) => w.path == worktree.path);
    return const Ok(null);
  }
}

/// In-memory [AgentChatRepo] seeded with [Seed.agentThreads] and messages.
class FakeAgentChatRepo implements AgentChatRepo {
  FakeAgentChatRepo({List<AgentThread>? threads, List<AgentMessage>? messages, this.latency = Duration.zero})
    : _threads = ValueStream(threads ?? Seed.agentThreads()) {
    for (final m in messages ?? Seed.agentMessages()) {
      final s = _messagesOf(m.threadId);
      s.value = [...s.value, m];
    }
  }

  final ValueStream<List<AgentThread>> _threads;
  final _messages = <String, ValueStream<List<AgentMessage>>>{};
  final Duration latency;
  bool failWrites = false;

  ValueStream<List<AgentMessage>> _messagesOf(String threadId) =>
      _messages.putIfAbsent(threadId, () => ValueStream(const []));

  List<AgentThread> _sorted(List<AgentThread> all) =>
      [...all]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Stream<List<AgentThread>> watchThreads({String? projectId}) => _threads.stream.map(
    (all) => _sorted([
      for (final t in all)
        if (projectId == null || t.projectId == projectId) t,
    ]),
  );

  @override
  Stream<List<AgentMessage>> watchMessages(String threadId) => _messagesOf(threadId).stream;

  @override
  Future<AppResult<AgentThread>> createThread(AgentThread thread) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    if (_threads.value.any((t) => t.id == thread.id)) {
      return Err(ConflictFailure('thread ${thread.id} exists'));
    }
    _threads.value = [..._threads.value, thread];
    return Ok(thread);
  }

  @override
  Future<AppResult<void>> post(AgentMessage message) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    final thread = _threads.value.where((t) => t.id == message.threadId).firstOrNull;
    if (thread == null) return Err(NotFoundFailure('thread ${message.threadId}'));
    final s = _messagesOf(message.threadId);
    s.value = [...s.value, message];
    final joins =
        !message.isFromUser &&
        message.kind != MessageKind.event &&
        !thread.participants.contains(message.from);
    final updated = thread.copyWith(
      participants: joins ? [...thread.participants, message.from] : null,
      updatedAt: message.createdAt,
    );
    _threads.value = [for (final t in _threads.value) t.id == thread.id ? updated : t];
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> link(String threadId, {String? runId, int? issueNumber}) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    _threads.value = [
      for (final t in _threads.value)
        t.id == threadId ? t.copyWith(runId: runId, issueNumber: issueNumber) : t,
    ];
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> flag(String threadId) async {
    await Future<void>.delayed(latency);
    _threads.value = [for (final t in _threads.value) t.id == threadId ? t.copyWith(needsYou: true) : t];
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> markSeen(String threadId) async {
    await Future<void>.delayed(latency);
    _threads.value = [for (final t in _threads.value) t.id == threadId ? t.copyWith(needsYou: false) : t];
    return const Ok(null);
  }
}

/// [AgentPublisher] that records PRs instead of pushing; numbers count up from 100.
class FakeAgentPublisher implements AgentPublisher {
  final opened = <({Worktree worktree, String title, String body, int number})>[];
  final merged = <(RepoRef, int)>[];
  bool failWrites = false;
  var _next = 100;

  @override
  Future<AppResult<int>> openPr(Worktree worktree, {required String title, required String body}) async {
    if (failWrites) return const Err(NetworkFailure());
    final n = _next++;
    opened.add((worktree: worktree, title: title, body: body, number: n));
    return Ok(n);
  }

  @override
  Future<AppResult<void>> merge(RepoRef repo, int prNumber) async {
    if (failWrites) return const Err(NetworkFailure());
    merged.add((repo, prNumber));
    return const Ok(null);
  }
}

/// [AgentLoop] that only records what the screens hand it (demo mode, tests).
class FakeAgentLoop implements AgentLoop {
  final handled = <Transition>[];
  var pokes = 0;

  @override
  Future<void> handle(AgentRun before, Transition transition) async => handled.add(transition);

  @override
  void poke() => pokes++;
}
