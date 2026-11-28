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
    expect(prs.where(core.matches).map((p) => p.number), [31, 29]);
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
}
