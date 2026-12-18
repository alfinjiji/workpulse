import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final t0 = DateTime(2026, 12, 1, 10);

  group('parseMeminfo', () {
    test('used is total minus MemAvailable, in bytes', () {
      final m = parseMeminfo('''
MemTotal:       16303612 kB
MemFree:         1203416 kB
MemAvailable:    6401204 kB
Buffers:          402112 kB
Cached:          5021044 kB
HugePages_Total:       0
''');
      expect(m.total, 16303612 * 1024);
      expect(m.available, 6401204 * 1024);
      expect(m.used, (16303612 - 6401204) * 1024);
    });

    test('old kernels without MemAvailable use free + buffers + cache', () {
      final m = parseMeminfo('MemTotal: 1000 kB\nMemFree: 100 kB\nBuffers: 50 kB\nCached: 200 kB\n');
      expect(m.available, 350 * 1024);
      expect(m.used, 650 * 1024);
    });

    test('garbage gives zeros instead of throwing', () {
      final m = parseMeminfo('nonsense\n:\nMemTotal: x kB');
      expect(m.total, 0);
      expect(m.used, 0);
    });
  });

  test('parseDf reads POSIX df output, keeping mounts with spaces', () {
    final e = parseDf('''
Filesystem     1-blocks         Used    Available Capacity Mounted on
/dev/nvme0n1p2 502392610816 380119871488 96656060416      80% /
/dev/sdb1      1000000      900000       100000       90% /mnt/big disk
''');
    expect(e, hasLength(2));
    expect(e[0].mount, '/');
    expect(e[0].size, 502392610816);
    expect(e[0].used, 380119871488);
    expect(e[0].freeFraction, closeTo(0.2027, 0.001));
    expect(e[1].mount, '/mnt/big disk');
  });

  group('NotificationPolicy (DND rules)', () {
    test('a category turned off is dropped', () {
      const p = NotificationPolicy(enabled: {NotificationCategory.board: false});
      expect(p.decide(NotificationCategory.board, t0), Delivery.none);
      expect(p.decide(NotificationCategory.containers, t0), Delivery.desktop);
    });

    test('inside DND hours notifications reach the bell only; the window wraps midnight', () {
      const p = NotificationPolicy(dnd: DndWindow(on: true, fromHour: 22, toHour: 8));
      Delivery at(int h) => p.decide(NotificationCategory.pullRequests, DateTime(2026, 12, 1, h, 30));
      expect(at(23), Delivery.bell);
      expect(at(3), Delivery.bell);
      expect(at(8), Delivery.desktop);
      expect(at(12), Delivery.desktop);
      expect(at(21), Delivery.desktop);
    });

    test('a daytime window, an equal from/to and DND off', () {
      const day = DndWindow(on: true, fromHour: 13, toHour: 14);
      expect(day.contains(13), isTrue);
      expect(day.contains(14), isFalse);
      expect(const DndWindow(on: true, fromHour: 9, toHour: 9).contains(9), isFalse);
      expect(const DndWindow(on: false, fromHour: 0, toHour: 23).contains(5), isFalse);
    });

    test('a category turned off stays dropped during DND', () {
      const p = NotificationPolicy(
        enabled: {NotificationCategory.board: false},
        dnd: DndWindow(on: true, fromHour: 0, toHour: 23),
      );
      expect(p.decide(NotificationCategory.board, t0), Delivery.none);
    });
  });

  group('PullNotifier', () {
    PullRequest pr({
      String author = 'alfin',
      ChecksState checks = ChecksState.pending,
      ReviewDecision review = ReviewDecision.none,
      PrState state = PrState.open,
    }) => PullRequest(
      id: 'PR_70',
      projectId: 'nestofar',
      repo: const RepoRef('o', 'nestofar'),
      number: 70,
      title: 'Stripe webhook retries',
      author: author,
      state: state,
      updatedAt: t0,
      checks: checks,
      reviewDecision: review,
      checkRuns: [
        const CheckRun(name: 'lint', state: ChecksState.success),
        CheckRun(
          name: 'test',
          state: checks == ChecksState.failure ? ChecksState.failure : ChecksState.pending,
        ),
      ],
    );

    test('the first poll is a baseline', () {
      final n = PullNotifier(me: 'alfin');
      expect(n.update([pr(checks: ChecksState.failure)], t0), isEmpty);
    });

    test('checks failing on my PR notify within one poll, naming the failing check', () {
      final n = PullNotifier(me: 'alfin')..update([pr()], t0);
      final out = n.update([pr(checks: ChecksState.failure)], t0);
      expect(out.single.title, 'Checks failed on PR #70');
      expect(out.single.body, contains('test failed'));
      expect(out.single.category, NotificationCategory.pullRequests);
      expect(out.single.subject, 'https://github.com/o/nestofar/pull/70');
      expect(out.single.actions.single.id, 'open-pr');
      // No change, no repeat.
      expect(n.update([pr(checks: ChecksState.failure)], t0), isEmpty);
    });

    test('checks passing, approved and changes requested', () {
      final n = PullNotifier(me: 'ALFIN')..update([pr()], t0);
      expect(n.update([pr(checks: ChecksState.success)], t0).single.title, 'Checks passed on PR #70');
      expect(
        n.update([pr(checks: ChecksState.success, review: ReviewDecision.approved)], t0).single.title,
        'PR #70 approved',
      );
      expect(
        n.update([pr(checks: ChecksState.success, review: ReviewDecision.changesRequested)], t0).single.title,
        'Changes requested on PR #70',
      );
    });

    test("other people's check results stay quiet; their PRs waiting for review notify", () {
      final n = PullNotifier(me: 'alfin')..update([pr(author: 'rkumar')], t0);
      expect(n.update([pr(author: 'rkumar', checks: ChecksState.failure)], t0), isEmpty);
      final out = n.update([pr(author: 'rkumar', review: ReviewDecision.reviewRequired)], t0);
      expect(out.single.title, 'Review requested on PR #70');
    });

    test('merged and closed PRs are ignored', () {
      final n = PullNotifier(me: 'alfin')..update([pr()], t0);
      expect(n.update([pr(state: PrState.merged, checks: ChecksState.failure)], t0), isEmpty);
    });

    test('a saved baseline survives a restart: changes since then notify, nothing repeats', () {
      final before = PullNotifier(me: 'alfin')..update([pr()], t0);
      final saved = jsonDecode(jsonEncode(before.baseline)) as Map<String, Object?>;
      final after = PullNotifier(me: 'alfin', baseline: saved);
      expect(after.update([pr(checks: ChecksState.failure)], t0).single.title, 'Checks failed on PR #70');
      final again = PullNotifier(me: 'alfin', baseline: after.baseline);
      expect(again.update([pr(checks: ChecksState.failure)], t0), isEmpty);
    });

    test('a baseline from another version is ignored (first poll stays quiet)', () {
      final n = PullNotifier(me: 'alfin', baseline: {'v': 99});
      expect(n.update([pr(checks: ChecksState.failure)], t0), isEmpty);
    });

    test('two pollers (app and background) give the same event the same id', () {
      final a = PullNotifier(me: 'alfin')..update([pr()], t0);
      final b = PullNotifier(me: 'alfin')..update([pr()], t0);
      final x = a.update([pr(checks: ChecksState.failure)], t0);
      final y = b.update([pr(checks: ChecksState.failure)], t0.add(const Duration(minutes: 3)));
      expect(x.single.id, y.single.id);
    });
  });

  group('boardNotification', () {
    final item = BoardItem(
      id: 'PVTI_62',
      kind: BoardItemKind.issue,
      number: 62,
      title: 'Face-grouping job queue',
      statusOptionId: 'prog',
      updatedAt: t0,
    );
    BoardChange change(
      BoardChangeKind kind, {
      BoardItem? now,
      BoardItem? before,
      List<String> fields = const [],
    }) => BoardChange(
      projectId: 'nestofar',
      kind: kind,
      item: now ?? item,
      before: before,
      fields: fields,
      boardTitle: 'Nestofar',
      statusName: 'In progress',
    );

    test('moves name the column', () {
      final n = boardNotification(change(BoardChangeKind.moved, before: item), t0, me: 'alfin')!;
      expect(n.title, '#62 moved to In progress');
      expect(n.body, 'Face-grouping job queue');
      expect(n.projectId, 'nestofar');
      expect(n.category, NotificationCategory.board);
    });

    test('new issues and cards newly assigned to me', () {
      expect(boardNotification(change(BoardChangeKind.added), t0)!.title, 'New issue #62 on Nestofar');
      final mine = BoardItem(
        id: item.id,
        kind: item.kind,
        number: 62,
        title: item.title,
        statusOptionId: 'prog',
        updatedAt: t0,
        assignees: const ['alfin'],
      );
      final assigned = change(BoardChangeKind.edited, now: mine, before: item, fields: const ['assignees']);
      expect(boardNotification(assigned, t0, me: 'alfin')!.title, '#62 assigned to you');
      expect(boardNotification(assigned, t0, me: 'rkumar'), isNull);
    });

    test('title edits, removals and drafts stay quiet', () {
      expect(
        boardNotification(change(BoardChangeKind.edited, before: item, fields: const ['title']), t0),
        isNull,
      );
      expect(boardNotification(change(BoardChangeKind.removed), t0), isNull);
      final draft = BoardItem(
        id: 'd',
        kind: BoardItemKind.draft,
        title: 'x',
        statusOptionId: 's',
        updatedAt: t0,
      );
      expect(boardNotification(change(BoardChangeKind.added, now: draft), t0), isNull);
    });
  });

  group('ContainerAlerts', () {
    DockerEvent ev(DockerEventKind kind, {int? exit, int? signal, int sec = 0}) => DockerEvent(
      kind: kind,
      containerId: 'c0ffee1234567890',
      containerName: 'nestofar-cache-1',
      project: 'nestofar',
      at: t0.add(Duration(seconds: sec)),
      exitCode: exit,
      signal: signal,
    );

    test('docker kill notifies with Logs and Restart', () {
      final a = ContainerAlerts();
      expect(a.handle(ev(DockerEventKind.kill, signal: 9)), isEmpty);
      final out = a.handle(ev(DockerEventKind.die, exit: 137));
      expect(out.single.title, 'nestofar-cache-1 was killed');
      expect(out.single.subject, 'c0ffee1234567890');
      expect(out.single.actions.map((x) => x.id), ['logs', 'restart']);
    });

    test('docker stop and compose down stay quiet, even when SIGKILL follows the timeout', () {
      final a = ContainerAlerts();
      a.handle(ev(DockerEventKind.kill, signal: 15));
      a.handle(ev(DockerEventKind.kill, signal: 9, sec: 10));
      expect(a.handle(ev(DockerEventKind.die, exit: 137, sec: 10)), isEmpty);
      expect(a.handle(ev(DockerEventKind.stop, sec: 10)), isEmpty);
    });

    test('a clean exit (0 or SIGTERM) is not a problem; a crash is', () {
      final a = ContainerAlerts();
      expect(a.handle(ev(DockerEventKind.die, exit: 0)), isEmpty);
      expect(
        a.handle(ev(DockerEventKind.die, exit: 1, sec: 700)).single.title,
        'nestofar-cache-1 stopped unexpectedly',
      );
    });

    test('OOM notifies once, not again for the exit that follows', () {
      final a = ContainerAlerts();
      expect(a.handle(ev(DockerEventKind.oom)).single.title, 'nestofar-cache-1 ran out of memory');
      expect(a.handle(ev(DockerEventKind.die, exit: 137, sec: 1)), isEmpty);
    });

    test('a restart loop becomes one notification', () {
      final a = ContainerAlerts();
      final out = [for (var i = 0; i < 6; i++) ...a.handle(ev(DockerEventKind.die, exit: 1, sec: i * 20))];
      expect(out.map((n) => n.title), [
        'nestofar-cache-1 stopped unexpectedly',
        'nestofar-cache-1 stopped unexpectedly',
        'nestofar-cache-1 restarted 3 times',
      ]);
      expect(out.last.body, contains('Exited with code 1.'));
    });
  });

  test('outboxFailureNotification names the change and offers Retry', () {
    final item = BoardItem(
      id: 'PVTI_67',
      kind: BoardItemKind.issue,
      number: 67,
      title: 'Album privacy',
      statusOptionId: 'todo',
      updatedAt: t0,
    );
    final op = OutboxOp(
      id: 'op1',
      type: OutboxOpType.moveItem,
      payload: BoardOps.move('nestofar', item, 'done'),
      createdAt: t0,
      nextTryAt: t0,
      attempts: kOutboxMaxAttempts,
      lastError: 'GitHub returned 502',
    );
    final n = outboxFailureNotification(op, t0);
    expect(n.title, 'Move of "Album privacy" didn\'t sync');
    expect(n.body, 'GitHub returned 502');
    expect(n.subject, 'PVTI_67');
    expect(n.projectId, 'nestofar');
    expect(n.actions.single.id, 'retry');
  });

  test('LowDiskAlarm warns once below the threshold and re-arms after recovering', () {
    final a = LowDiskAlarm();
    AppNotification? at(double free, {int warn = 15}) =>
        a.check(mount: '/', freePercent: free, warnPercent: warn, freeBytes: 1 << 30, now: t0);
    expect(at(40), isNull);
    expect(at(14)!.title, 'Low disk space on /');
    expect(at(12), isNull);
    expect(at(16), isNull); // not recovered enough
    expect(at(13), isNull);
    expect(at(18), isNull); // recovered
    expect(at(10), isNotNull);
    expect(at(5, warn: 0), isNull); // turned off
  });
}
