import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/notifications/data/db_notification_center.dart';
import 'package:workpulse/features/notifications/data/desktop_notifier.dart';
import 'package:workpulse/features/notifications/data/notification_sources.dart';
import 'package:workpulse_core/workpulse_core.dart';

class RecordingDesktop implements DesktopNotifier {
  final shown = <AppNotification>[];
  final dismissed = <String>[];

  @override
  Future<void> show(AppNotification n) async => shown.add(n);

  @override
  Future<void> dismiss(String notificationId) async => dismissed.add(notificationId);

  @override
  Stream<NotificationTap> get taps => const Stream.empty();
}

void main() {
  late AppDatabase db;
  late RecordingDesktop desktop;
  var policy = const NotificationPolicy();
  late DbNotificationCenter center;
  final t0 = DateTime(2026, 12, 1, 10);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    desktop = RecordingDesktop();
    policy = const NotificationPolicy();
    center = DbNotificationCenter(db, policy: () => policy, desktop: desktop);
  });
  tearDown(() => db.close());

  AppNotification note(String id, {NotificationCategory c = NotificationCategory.containers, DateTime? at}) =>
      AppNotification(
        id: id,
        category: c,
        title: 'Title $id',
        body: 'Body',
        at: at ?? t0,
        projectId: 'nestofar',
        subject: 'c0ffee',
        actions: const [NotificationAction(id: 'logs', label: 'Logs')],
      );

  group('DbNotificationCenter', () {
    test('stores notifications newest first and shows them on the desktop', () async {
      await center.post(note('a', at: t0));
      await center.post(note('b', at: t0.add(const Duration(minutes: 1))));
      final list = await center.watch().first;
      expect(list.map((n) => n.id), ['b', 'a']);
      final a = list.last;
      expect(a.category, NotificationCategory.containers);
      expect(a.subject, 'c0ffee');
      expect(a.projectId, 'nestofar');
      expect(a.actions.single.label, 'Logs');
      expect(desktop.shown.map((n) => n.id), ['a', 'b']);
    });

    test('categories that are off are dropped; DND hours keep them off the desktop', () async {
      policy = const NotificationPolicy(enabled: {NotificationCategory.board: false});
      await center.post(note('off', c: NotificationCategory.board));
      expect(await center.watch().first, isEmpty);

      policy = const NotificationPolicy(dnd: DndWindow(on: true, fromHour: 9, toHour: 11));
      await center.post(note('quiet'));
      expect((await center.watch().first).single.id, 'quiet');
      expect(desktop.shown, isEmpty);
    });

    test('keeps the last 200', () async {
      for (var i = 0; i < kKeepNotifications + 5; i++) {
        await center.post(note('n$i', at: t0.add(Duration(seconds: i))));
      }
      final list = await center.watch().first;
      expect(list, hasLength(kKeepNotifications));
      expect(list.first.id, 'n204');
      expect(list.any((n) => n.id == 'n4'), isFalse);
    });

    test('mark read dismisses the pop-up; mark all read', () async {
      await center.post(note('a'));
      await center.post(note('b'));
      await center.markRead('a');
      expect(desktop.dismissed, ['a']);
      expect((await center.watch().first).where((n) => !n.read).map((n) => n.id), ['b']);
      await center.markAllRead();
      expect((await center.watch().first).every((n) => n.read), isTrue);
    });
  });

  group('NotificationSources', () {
    test('a newer release is announced once per version, across restarts, unless dismissed', () async {
      String? stored;
      Future<void> check(NotificationSources s, Release? r, {String? dismissed}) => s.onRelease(
        r,
        current: '0.3.0',
        dismissed: dismissed,
        notified: () async => stored,
        markNotified: (v) async => stored = v,
      );
      Release rel(String v) => Release(version: v, notes: '', publishedAt: t0);
      NotificationSources fresh() =>
          NotificationSources(center: center, me: () => null, diskWarnPercent: () => 15, clock: () => t0);

      final first = fresh();
      await check(first, null);
      await check(first, rel('0.4.0'));
      await check(first, rel('0.4.0')); // the hourly re-check
      await check(fresh(), rel('0.4.0')); // a restart
      await check(fresh(), rel('0.4.1'), dismissed: '0.4.1');
      await check(fresh(), rel('0.5.0'));
      await Future<void>.delayed(Duration.zero);

      final bell = await center.watch().first;
      expect(
        bell.map((n) => n.title),
        unorderedEquals(['WorkPulse 0.4.0 is available', 'WorkPulse 0.5.0 is available']),
      );
      expect(bell.first.category, NotificationCategory.updates);
      expect(desktop.shown, hasLength(2));
    });

    test('a killed container and a failed PR check reach the bell', () async {
      final events = StreamController<DockerEvent>();
      final sources = NotificationSources(
        center: center,
        me: () => 'alfin',
        diskWarnPercent: () => 15,
        dockerEvents: events.stream,
        clock: () => t0,
      );
      addTearDown(sources.dispose);

      events
        ..add(
          DockerEvent(
            kind: DockerEventKind.kill,
            containerId: 'c1',
            containerName: 'shop-db-1',
            project: 'shop',
            at: t0,
            signal: 9,
          ),
        )
        ..add(
          DockerEvent(
            kind: DockerEventKind.die,
            containerId: 'c1',
            containerName: 'shop-db-1',
            project: 'shop',
            at: t0,
            exitCode: 137,
          ),
        );
      await pumpEventQueue();

      PullRequest pr(ChecksState checks) => PullRequest(
        id: 'PR_1',
        projectId: 'shop',
        repo: const RepoRef('o', 'shop'),
        number: 12,
        title: 'Cart totals',
        author: 'alfin',
        state: PrState.open,
        updatedAt: t0,
        checks: checks,
      );
      sources
        ..onPulls([pr(ChecksState.pending)])
        ..onPulls([pr(ChecksState.failure)]);
      await pumpEventQueue();

      final titles = (await center.watch().first).map((n) => n.title).toSet();
      expect(titles, {'shop-db-1 was killed', 'Checks failed on PR #12'});
      await events.close();
    });

    test('low disk warns once; a notes sync error once until it recovers', () async {
      final sources = NotificationSources(
        center: center,
        me: () => null,
        diskWarnPercent: () => 15,
        clock: () => t0,
      );
      ResourceSnapshot snap(int usedOf100) => ResourceSnapshot(
        memTotal: 1,
        memUsed: 0,
        memDocker: 0,
        diskTotal: 100,
        diskUsed: usedOf100,
        diskDocker: 0,
        diskMount: '/var/lib/docker',
        at: t0,
      );
      sources
        ..onResources(snap(90))
        ..onResources(snap(91))
        ..onNotes(const NotesSyncError('Drive said 500'))
        ..onNotes(const NotesSyncError('Drive said 500'));
      await pumpEventQueue();
      final list = await center.watch().first;
      expect(list.map((n) => n.title).toList()..sort(), [
        'Low disk space on /var/lib/docker',
        "Notes didn't sync",
      ]);
      await sources.dispose();
    });
  });
}
