import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('annotations parse; a billing refusal is recognised', () {
    final list = JobAnnotation.listFromJson([
      {
        'path': '.github',
        'start_line': 1,
        'annotation_level': 'failure',
        'title': '',
        'message':
            'The job was not started because recent account payments have failed or your spending limit '
            'needs to be increased. Please check the \'Billing & plans\' section in your settings',
      },
      {'annotation_level': 'warning', 'title': 'Node 16', 'message': 'deprecated'},
    ]);
    expect(list, hasLength(2));
    expect(list[0].level, AnnotationLevel.failure);
    expect(list[0].title, isNull);
    expect(list[0].isBillingBlock, isTrue);
    expect(list[1].level, AnnotationLevel.warning);
    expect(list[1].isBillingBlock, isFalse);
  });

  test('a job that failed without a runner or a step never started', () {
    WorkflowJob job({
      List<JobStep> steps = const [],
      String? runner,
      RunConclusion c = RunConclusion.failure,
    }) => WorkflowJob(
      id: 1,
      runId: 2,
      name: 'Build',
      status: RunStatus.completed,
      conclusion: c,
      htmlUrl: Uri.parse('https://github.com'),
      runnerName: runner,
      steps: steps,
    );
    expect(jobNeverStarted(job()), isTrue);
    expect(jobNeverStarted(job(runner: 'GitHub Actions 2')), isFalse);
    expect(jobNeverStarted(job(c: RunConclusion.skipped)), isFalse);
    expect(
      jobNeverStarted(
        job(
          steps: [const JobStep(number: 1, name: 'Set up', status: RunStatus.completed)],
        ),
      ),
      isFalse,
    );
  });

  test('a raw log reads without timestamps or group markers, tail only', () {
    const raw =
        '\uFEFF2026-12-21T11:45:07.1234567Z ##[group]Run actions/checkout@v4\n'
        '2026-12-21T11:45:07.2Z with: x\n'
        '2026-12-21T11:45:08Z ##[endgroup]\n'
        '2026-12-21T11:45:09.0Z ##[error]Process completed with exit code 1.\n';
    final all = readableJobLog(raw);
    expect(all.lines, [
      '▸ Run actions/checkout@v4',
      'with: x',
      '##[error]Process completed with exit code 1.',
    ]);
    expect(all.cut, 0);
    final tail = readableJobLog(raw, maxLines: 1);
    expect(tail.lines, ['##[error]Process completed with exit code 1.']);
    expect(tail.cut, 2);
  });
}
