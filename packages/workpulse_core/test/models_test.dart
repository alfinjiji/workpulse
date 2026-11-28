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
}
