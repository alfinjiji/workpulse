import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final now = DateTime(2026, 12, 1, 9);

  AgentRun run({
    TokenUsage usage = TokenUsage.zero,
    int extra = 0,
    List<String> failures = const [],
    String? feedback,
  }) => AgentRun(
    id: 'r',
    projectId: 'p',
    title: 'Add export',
    issueNumber: 3,
    roleId: 'dev',
    step: WorkflowStep.code,
    status: AgentRunStatus.queued,
    usage: usage,
    extraBudget: extra,
    failures: failures,
    feedback: feedback,
    createdAt: now,
    updatedAt: now,
  );

  Lesson lesson(
    String id,
    String rule, {
    String? projectId = 'p',
    String? roleId,
    List<String> tags = const [],
    int hits = 1,
    LessonStatus status = LessonStatus.active,
    Duration age = const Duration(days: 1),
  }) => Lesson(
    id: id,
    projectId: projectId,
    roleId: roleId,
    tags: tags,
    rule: rule,
    source: LessonSource.failedChecks,
    evidence: 'PR #1',
    hits: hits,
    status: status,
    createdAt: now.subtract(age),
  );

  group('budget', () {
    const budget = TokenBudget(perTask: 10000, perDay: 50000);

    test('cache reads count 10%', () {
      const u = TokenUsage(input: 1000, output: 500, cacheRead: 20000, cacheWrite: 300);
      expect(u.weighted, 1000 + 500 + 300 + 2000);
    });

    test('per-task cap includes tokens the user added', () {
      final r = run(usage: const TokenUsage(input: 10000));
      expect(isOverTaskBudget(r, budget), isTrue);
      expect(isOverTaskBudget(run(usage: const TokenUsage(input: 10000), extra: 5000), budget), isFalse);
      expect(taskRemaining(r, budget), 0);
      expect(taskRemaining(run(usage: const TokenUsage(input: 4000)), budget), 6000);
    });

    test('a step starts only with task and day budget left', () {
      expect(canStartStep(run(), budget, usedToday: 49999), isTrue);
      expect(canStartStep(run(), budget, usedToday: 50000), isFalse);
      expect(dayRemaining(budget, 60000), 0);
      expect(taskFraction(run(usage: const TokenUsage(input: 2500)), budget), 0.25);
    });
  });

  group('context pack', () {
    final role = roleById('dev')!;

    test('the prefix is byte-identical across tasks of a role', () {
      final a = buildContextPack(role: role, run: run(), projectRules: 'Use drift.', handoff: 'plan A');
      final b = buildContextPack(
        role: role,
        run: run(failures: ['x_test.dart:1 failed'], feedback: 'rename'),
        projectRules: 'Use drift.',
        handoff: 'a very different plan B',
        lessons: [lesson('l1', 'Bump schemaVersion.')],
      );
      expect(a.prefix, b.prefix);
      expect(a.prefix, startsWith(role.prompt));
      expect(a.prefix, isNot(contains('plan A')));
      expect(b.suffix, contains('## Failing checks'));
      expect(b.suffix, contains('## Feedback\nrename'));
      expect(b.suffix, contains('- Bump schemaVersion.'));
    });

    test('the suffix stays within the limit: lessons go first, then the handoff is cut', () {
      final lessons = [for (var i = 0; i < 5; i++) lesson('l$i', 'Rule number $i ${'word ' * 30}')];
      final pack = buildContextPack(
        role: role,
        run: run(),
        handoff: 'plan ' * 200,
        lessons: lessons,
        maxSuffixTokens: 300,
      );
      expect(estimateTokens(pack.suffix), lessThanOrEqualTo(300));
      expect(pack.suffix, contains('## Handoff'));

      final cut = buildContextPack(role: role, run: run(), handoff: 'plan ' * 2000, maxSuffixTokens: 300);
      expect(estimateTokens(cut.suffix), lessThanOrEqualTo(300));
      expect(cut.suffix, contains('[…cut]'));
    });

    test('secrets are masked in the task part', () {
      final pack = buildContextPack(
        role: role,
        run: run(feedback: 'token ghp_abcdefghijklmnopqrstuvwxyz0123456789 and hunter2'),
        secretValues: ['hunter2'],
      );
      expect(pack.suffix, isNot(contains('ghp_abcdefghijklmnopqrstuvwxyz0123456789')));
      expect(pack.suffix, isNot(contains('hunter2')));
    });
  });

  group('lesson ranker', () {
    const query = LessonQuery(projectId: 'p', roleId: 'dev', terms: ['drift', 'migration', 'schema']);

    test('top 5 within 300 tokens, pinned first, archived and other projects left out', () {
      final lessons = [
        for (var i = 0; i < 8; i++) lesson('m$i', 'drift migration rule $i', hits: i + 1),
        lesson('pin', 'Use AppColors tokens.', status: LessonStatus.pinned),
        lesson('arch', 'drift migration archived', status: LessonStatus.archived),
        lesson('other', 'drift migration other project', projectId: 'q'),
        lesson('qa', 'drift migration for qa', roleId: 'qa'),
        lesson('global', 'drift schema everywhere', projectId: null, hits: 9),
      ];
      final top = rankLessons(lessons, query, now: now);
      expect(top, hasLength(5));
      expect(top.first.id, 'pin');
      expect(top.map((l) => l.id), isNot(containsAll(['arch', 'other', 'qa'])));
      expect(top.map((l) => l.id), contains('global'));
      expect(top.fold<int>(0, (s, l) => s + estimateTokens(l.rule) + 2), lessThanOrEqualTo(300));
    });

    test('the token limit wins over the count', () {
      final long = [for (var i = 0; i < 5; i++) lesson('l$i', 'drift ${'word ' * 39}')];
      final top = rankLessons(long, query, now: now, maxTokens: 120);
      expect(top.fold<int>(0, (s, l) => s + estimateTokens(l.rule) + 2), lessThanOrEqualTo(120));
      expect(top.length, lessThan(5));
    });

    test('more hits and recent use rank higher; no match is left out', () {
      final top = rankLessons(
        [
          lesson('old', 'drift migration', age: const Duration(days: 200)),
          lesson('new', 'drift migration'),
          lesson('none', 'unrelated rule'),
        ],
        query,
        now: now,
      );
      expect(top.map((l) => l.id), ['new', 'old']);
    });

    test('promotion, expiry and clamping', () {
      expect(shouldPromote(lesson('a', 'x', hits: 3).copyWith(hitProjects: {'p', 'q'})), isTrue);
      expect(shouldPromote(lesson('a', 'x', hits: 3).copyWith(hitProjects: {'p'})), isFalse);
      expect(isExpired(lesson('a', 'x', age: const Duration(days: 91)), now), isTrue);
      expect(
        isExpired(lesson('a', 'x', age: const Duration(days: 91), status: LessonStatus.pinned), now),
        isFalse,
      );
      expect(
        isExpired(lesson('a', 'x', age: const Duration(days: 91)).copyWith(userEdited: true), now),
        isFalse,
      );
      expect(clampRule('w ' * 60).split(' '), hasLength(kMaxLessonWords));
    });
  });

  test('trimFailures keeps unique error lines and drops stack frames', () {
    final out = [
      'Running 12 tests',
      'test/a_test.dart:12: Expected: 3',
      '  Actual: 4',
      '  package:matcher/expect.dart 41 fail',
      'test/a_test.dart:12: Expected: 3',
      for (var i = 0; i < 100; i++) 'error $i in lib/x.dart:$i',
    ].join('\n');
    final lines = trimFailures(out);
    expect(lines.first, 'test/a_test.dart:12: Expected: 3');
    expect(lines.where((l) => l.contains('a_test')), hasLength(1));
    expect(lines.any((l) => l.contains('matcher')), isFalse);
    expect(lines, hasLength(kMaxFailureLines));
  });

  group('roles', () {
    test('seven built-ins with unique ids; only coders edit', () {
      expect(builtInRoles, hasLength(7));
      expect(builtInRoles.map((r) => r.id).toSet(), hasLength(7));
      for (final r in builtInRoles) {
        expect(estimateTokens(r.prompt), lessThanOrEqualTo(kMaxRolePromptTokens), reason: r.id);
        expect(r.allowedTools.any((t) => t == 'Edit' || t == 'Write'), r.canEdit, reason: r.id);
        expect(r.allowedTools, isNot(contains('Bash')), reason: r.id);
      }
    });

    test('labels and check tools', () {
      expect(agentLabel('dev'), 'agent:dev');
      expect(roleFromLabels(['bug', 'agent:qa']), 'qa');
      expect(roleFromLabels(['agent:']), isNull);
      expect(checkTools(['flutter test --timeout 30s', ' ', 'dart analyze']), [
        'Bash(flutter test:*)',
        'Bash(dart analyze:*)',
      ]);
    });
  });

  group('custom roles', () {
    Result<AgentRole, String> build({
      String name = 'Docs writer',
      String prompt = 'You write the docs.',
      List<String> tools = const ['Read', 'Write'],
      Iterable<String> taken = const [],
      String? id,
    }) => buildCustomRole(
      id: id,
      name: name,
      color: 0xFF5EC8E5,
      accessory: AvatarAccessory.lens,
      prompt: prompt,
      tools: tools,
      model: ModelTier.haiku,
      takenIds: taken,
    );

    test('a slug id unique among built-in and existing roles; edit roles can change code', () {
      final r = (build() as Ok<AgentRole, String>).value;
      expect((r.id, r.isCustom, r.canEdit, r.defaultModel), ('docs-writer', true, true, ModelTier.haiku));
      expect((build(taken: ['docs-writer']) as Ok<AgentRole, String>).value.id, 'docs-writer-2');
      expect((build(name: 'Dev') as Ok<AgentRole, String>).value.id, 'dev-2', reason: 'never a built-in id');
      expect(
        (build(id: 'docs-writer', taken: ['docs-writer']) as Ok<AgentRole, String>).value.id,
        'docs-writer',
      );
      final reader = (build(tools: ['Grep', 'Read', 'Bash']) as Ok<AgentRole, String>).value;
      expect(reader.canEdit, isFalse);
      expect(reader.allowedTools, ['Read', 'Grep']);
    });

    test('refuses an empty name or prompt, no tools, or a prompt over 400 tokens', () {
      expect(build(name: ' '), isA<Err<AgentRole, String>>());
      expect(build(prompt: ''), isA<Err<AgentRole, String>>());
      expect(build(tools: []), isA<Err<AgentRole, String>>());
      expect((build(prompt: 'x' * 1700) as Err<AgentRole, String>).error, contains('425 tokens'));
    });
  });

  test('lesson keywords match the words of a title, not the whole title', () {
    final l = Lesson(
      id: 'l',
      rule: 'Retry queue jobs with backoff',
      source: LessonSource.failedChecks,
      evidence: '',
      createdAt: now,
    );
    expect(keywordScore(l, ['Queue retry job']), greaterThan(0.6));
    expect(keywordScore(l, ['Login page']), 0);
  });
}
