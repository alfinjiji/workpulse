import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('compareVersions orders releases and pre-releases', () {
    expect(compareVersions('1.2.0', '1.1.3'), greaterThan(0));
    expect(compareVersions('v1.0.0', '1.0.0'), 0);
    expect(compareVersions('1.0.0-rc.1', '1.0.0'), lessThan(0));
    expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareVersions('1.0', '1.0.1'), lessThan(0));
  });

  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(16 * 1024 * 1024 * 1024), '16.0 GB');
  });

  test('Note.taskRefs finds #123 references once each', () {
    final n = Note(
      id: 'x',
      title: 't',
      body: 'See #58 and #61, again #58. Not a&#39;',
      updatedAt: DateTime(2026),
    );
    expect(n.taskRefs, [58, 61]);
  });

  test('PullFilter matches by project and state; empty projects means all', () {
    final prs = Seed.pulls();
    const all = PullFilter();
    expect(prs.where(all.matches).every((p) => p.state == PrState.open || p.state == PrState.draft), isTrue);
    const core = PullFilter(projectIds: {'core-be'}, states: {PrState.open});
    expect(prs.where(core.matches).map((p) => p.number), [412]);
    const any = PullFilter(states: {});
    expect(prs.where(any.matches).length, prs.length);
  });

  test('GitHubAccount initials', () {
    expect(const GitHubAccount(login: 'alfinjiji', name: 'Alfin Jiji').initials, 'AJ');
    expect(const GitHubAccount(login: 'rkumar').initials, 'RK');
  });

  test('DiskUsage.safeReclaimable excludes volumes', () {
    const df = DiskUsage(
      images: 10,
      imagesReclaimable: 4,
      containers: 3,
      containersReclaimable: 1,
      volumes: 20,
      volumesReclaimable: 15,
      buildCache: 6,
      buildCacheReclaimable: 6,
    );
    expect(df.safeReclaimable, 11);
    expect(df.total, 39);
  });

  test('PrStatusFilter: Open includes drafts; All matches everything', () {
    expect(PrStatusFilter.open.states, {PrState.open, PrState.draft});
    expect(PrStatusFilter.merged.matches(PrState.open), isFalse);
    expect(PrStatusFilter.all.states, PrState.values.toSet());
  });

  test('PR checks and branch summaries', () {
    final byNumber = {for (final p in Seed.pulls()) p.number: p};
    expect(byNumber[71]!.checksSummary, '8/12 running');
    expect(byNumber[69]!.checksSummary, '12/12 passed');
    expect(byNumber[70]!.checksSummary, '1 failing');
    expect(byNumber[409]!.checksSummary, 'not run');
    expect(byNumber[71]!.branchSummary, '#71 · feat/58-multipart → main');
    expect(byNumber[405]!.branchSummary, '#405 · merged into develop');
    expect(byNumber[71]!.htmlUrl.toString(), 'https://github.com/alfinjiji/nestofar/pull/71');
  });

  test('BoardFilter matches title, #number, label, mine and labels', () {
    final item = BoardItem(
      id: 'x',
      kind: BoardItemKind.issue,
      number: 58,
      title: 'S3 multipart uploads',
      statusOptionId: 'todo',
      labels: const ['backend', 'storage'],
      assignees: const ['alfinjiji'],
      updatedAt: DateTime(2026),
    );
    expect(const BoardFilter().matches(item), isTrue);
    expect(const BoardFilter(query: 'multipart').matches(item), isTrue);
    expect(const BoardFilter(query: '#58').matches(item), isTrue);
    expect(const BoardFilter(query: '58').matches(item), isTrue);
    expect(const BoardFilter(query: '#5').matches(item), isFalse);
    expect(const BoardFilter(query: 'stor').matches(item), isTrue);
    expect(const BoardFilter(mineOnly: true).matches(item, me: 'alfinjiji'), isTrue);
    expect(const BoardFilter(mineOnly: true).matches(item, me: 'rkumar'), isFalse);
    expect(const BoardFilter(labels: {'bug'}).matches(item), isFalse);
    expect(const BoardFilter(labels: {'bug', 'storage'}).matches(item), isTrue);
  });

  test('formatRelative', () {
    final now = DateTime(2026, 11, 28, 12);
    expect(formatRelative(now.subtract(const Duration(seconds: 10)), now: now), 'just now');
    expect(formatRelative(now.subtract(const Duration(minutes: 4)), now: now), '4m ago');
    expect(formatRelative(now.subtract(const Duration(hours: 3)), now: now), '3h ago');
    expect(formatRelative(now.subtract(const Duration(days: 2)), now: now), '2d ago');
    expect(formatRelative(DateTime(2026, 1, 5), now: now), '2026-01-05');
  });

  test('formatElapsed switches to days from 24h; the long form spells it out', () {
    expect(formatElapsed(const Duration(seconds: -5)), '0s');
    expect(formatElapsed(const Duration(seconds: 21)), '21s');
    expect(formatElapsed(const Duration(seconds: 65)), '1m 05s');
    expect(formatElapsed(const Duration(minutes: 123)), '2h 03m');
    expect(formatElapsed(const Duration(hours: 97, minutes: 47)), '4d 1h');
    expect(formatElapsed(const Duration(hours: 48, minutes: 5)), '2d');
    expect(formatElapsedLong(const Duration(hours: 25, minutes: 47)), '1 day 1 hour 47 minutes');
    expect(formatElapsedLong(const Duration(hours: 97, minutes: 47, seconds: 9)), '4 days 1 hour 47 minutes');
    expect(formatElapsedLong(const Duration(minutes: 5, seconds: 3)), '5 minutes 3 seconds');
    expect(formatElapsedLong(Duration.zero), '0 seconds');
  });

  group('WorkflowRun.duration', () {
    final created = DateTime.utc(2026, 7, 12, 10);
    WorkflowRun run({RunStatus status = RunStatus.completed, DateTime? started, DateTime? finished}) =>
        WorkflowRun(
          id: 1,
          name: 'Deploy',
          runNumber: 1,
          headBranch: 'main',
          headSha: 'abc',
          event: 'push',
          actor: 'me',
          status: status,
          createdAt: created,
          // Bumped months later (log expiry): never used as the end.
          updatedAt: created.add(const Duration(days: 150)),
          htmlUrl: Uri.parse('https://github.com'),
          startedAt: started,
          finishedAt: finished,
        );

    test('runs from the latest attempt start to the last job end', () {
      final r = run(
        started: created.add(const Duration(minutes: 1)),
        finished: created.add(const Duration(minutes: 4)),
      );
      expect(r.duration(DateTime.utc(2027)), const Duration(minutes: 3));
    });

    test('unknown end of a finished run is null, not updated_at', () {
      expect(run().duration(DateTime.utc(2027)), isNull);
    });

    test('an active run counts up to now', () {
      final r = run(status: RunStatus.inProgress);
      expect(r.duration(created.add(const Duration(seconds: 30))), const Duration(seconds: 30));
    });

    test('reads run_started_at', () {
      final r = WorkflowRun.fromJson({
        'id': 1,
        'created_at': '2026-12-08T09:58:00Z',
        'run_started_at': '2026-12-08T10:00:00Z',
      });
      expect(r.startedAt, DateTime.utc(2026, 12, 8, 10));
    });
  });

  group('PullRequest.mergeBlocker', () {
    PullRequest pr({Mergeable mergeable = Mergeable.mergeable, ChecksState checks = ChecksState.success}) =>
        PullRequest(
          id: 'x',
          projectId: 'p',
          repo: const RepoRef('o', 'r'),
          number: 1,
          title: 't',
          author: 'a',
          state: PrState.open,
          updatedAt: DateTime(2026),
          mergeable: mergeable,
          checks: checks,
        );

    test('conflicts and failing or running checks block; green or no checks do not', () {
      expect(pr(mergeable: Mergeable.conflicting).mergeBlocker, contains('conflicts'));
      expect(pr(checks: ChecksState.failure).mergeBlocker, contains('failing'));
      expect(pr(checks: ChecksState.pending).mergeBlocker, contains('still running'));
      expect(pr().mergeBlocker, isNull);
      expect(pr(checks: ChecksState.none, mergeable: Mergeable.unknown).mergeBlocker, isNull);
    });
  });
}
