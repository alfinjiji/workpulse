import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/agents/data/lesson_capture.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final at = DateTime(2026, 12, 12, 10);
  late FakeLessonStore store;
  late FakeLocalModel model;
  late String rule;

  LessonCapture capture() => LessonCapture(model: model, lessons: store, clock: () => at);

  setUp(() {
    store = FakeLessonStore(lessons: const [], clock: () => at);
    rule = 'Run the migration check before pushing schema changes';
    model = FakeLocalModel(
      isAvailable: true,
      reply: (_) => {
        'rule': rule,
        'tags': ['Migration', 'schema', ''],
      },
    );
  });

  test('a mistake becomes one short rule with tags; secrets never reach the model', () async {
    final l = await capture().capture(
      source: LessonSource.failedChecks,
      evidence: 'drift migration test failed\nGITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789',
      projectId: 'nestofar',
      roleId: 'dev',
      label: '#62 failedChecks',
    );
    expect(l!.rule, rule);
    expect(l.tags, ['migration', 'schema']);
    expect((l.projectId, l.roleId, l.evidence), ('nestofar', 'dev', '#62 failedChecks'));
    expect(model.prompts.single.user, isNot(contains('ghp_abcdef')));
  });

  test('a rule that says the same as an existing one is a hit on it, not a new lesson', () async {
    await capture().capture(
      source: LessonSource.failedChecks,
      evidence: 'x',
      projectId: 'nestofar',
      roleId: 'dev',
    );
    rule = 'Always run the migration check before pushing any schema changes';
    final again = await capture().capture(
      source: LessonSource.principalReview,
      evidence: 'y',
      projectId: 'nestofar',
      roleId: 'dev',
    );
    expect(store.all, hasLength(1));
    expect(again!.hits, 2);
    expect(again.rule, 'Run the migration check before pushing schema changes');

    // Another role keeps its own lesson.
    await capture().capture(
      source: LessonSource.failedChecks,
      evidence: 'z',
      projectId: 'nestofar',
      roleId: 'qa',
    );
    expect(store.all, hasLength(2));
  });

  test('no local model, an empty reply or empty evidence: nothing is saved', () async {
    expect(
      await capture().capture(source: LessonSource.failedChecks, evidence: '  ', projectId: 'nestofar'),
      isNull,
    );
    model.isAvailable = false;
    expect(
      await capture().capture(source: LessonSource.failedChecks, evidence: 'x', projectId: 'nestofar'),
      isNull,
    );
    model
      ..isAvailable = true
      ..reply = (_) => const {'rule': ''};
    expect(
      await capture().capture(source: LessonSource.failedChecks, evidence: 'x', projectId: 'nestofar'),
      isNull,
    );
    expect(store.all, isEmpty);
  });
}
