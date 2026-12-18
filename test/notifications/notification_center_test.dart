import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/settings_store.dart';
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

    test('an id already posted (by the background check or before a restart) is not posted again', () async {
      await center.post(note('a'));
      await center.markRead('a');
      await center.post(note('a', at: t0.add(const Duration(minutes: 5))));
      final list = await center.watch().first;
      expect(list.single.read, isTrue, reason: 'stays read');
      expect(desktop.shown, hasLength(1), reason: 'no second pop-up');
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

    test('clear all deletes every notification and its pop-up', () async {
      await center.post(note('a'));
      await center.post(note('b'));
      await center.clearAll();
      expect(await center.watch().first, isEmpty);
      expect(desktop.dismissed, unorderedEquals(['a', 'b']));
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
      await sources.onPulls([pr(ChecksState.pending)]);
      await sources.onPulls([pr(ChecksState.failure)]);
      await pumpEventQueue();

      final titles = (await center.watch().first).map((n) => n.title).toSet();
      expect(titles, {'shop-db-1 was killed', 'Checks failed on PR #12'});
      await events.close();
    });

    test('the PR baseline is kept, so a restart notifies what changed meanwhile', () async {
      final store = MemorySettingsStore();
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
      final before = NotificationSources(
        center: center,
        me: () => 'alfin',
        diskWarnPercent: () => 10,
        baselines: store,
      );
      await before.onPulls([pr(ChecksState.pending)]);
      await before.dispose();
      expect(store.values[kPrBaselineKey], isNotNull);

      final after = NotificationSources(
        center: center,
        me: () => 'alfin',
        diskWarnPercent: () => 10,
        baselines: store,
      );
      await after.onPulls([pr(ChecksState.failure)]);
      await pumpEventQueue();
      expect((await center.watch().first).map((n) => n.title), ['Checks failed on PR #12']);
      await after.dispose();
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
    test('low battery warns once while discharging; every mounted disk is watched unless ignored', () async {
      final sources = NotificationSources(
        center: center,
        me: () => null,
        diskWarnPercent: () => 15,
        batteryAlertPercent: () => 15,
        ignoredMounts: () => ['/media/usb'],
        clock: () => t0,
      );
      ResourceSnapshot snap(int percent, BatteryStatus status) => ResourceSnapshot(
        memTotal: 1,
        memUsed: 0,
        memDocker: 0,
        diskTotal: 100,
        diskUsed: 10,
        diskDocker: 0,
        at: t0,
        battery: BatteryInfo([BatteryCell(name: 'BAT0', percent: percent, status: status)]),
      );
      MountUsage mount(String at, int used) =>
          MountUsage(device: '/dev/x', mount: at, fstype: 'ext4', total: 100, used: used, free: 100 - used);
      sources
        ..onResources(snap(40, BatteryStatus.discharging))
        ..onResources(snap(12, BatteryStatus.charging))
        ..onResources(snap(12, BatteryStatus.discharging))
        ..onResources(snap(11, BatteryStatus.discharging))
        ..onMounts([mount('/', 50), mount('/media/backup', 94), mount('/media/usb', 99)]);
      await pumpEventQueue();
      final list = await center.watch().first;
      expect(list.map((n) => n.title).toList()..sort(), [
        'Battery at 12%',
        'Low disk space on /media/backup',
      ]);
      expect(list.every((n) => n.category == NotificationCategory.system), isTrue);
      await sources.dispose();
    });
    group('PipelineNotifications', () {
      test('posts a failed default-branch run, a deploy, an offline host and a long queue', () async {
        var now = t0;
        final ci = _Ci();
        final hosts = StreamController<List<RunnerHost>>.broadcast();
        final feed = PipelineNotifications(
          center: center,
          ci: ci,
          hostRepo: _Hosts(hosts.stream),
          queueWait: () => const Duration(minutes: 15),
          clock: () => now,
          tick: const Duration(hours: 1),
        );
        addTearDown(feed.dispose);
        const project = PipelineProject(projectId: 'shop', repo: RepoRef('o', 'shop'), enabled: true);
        feed.setProjects([project, const PipelineProject(projectId: 'off', repo: RepoRef('o', 'off'))]);
        await pumpEventQueue();
        expect(ci.watched, {'shop'});

        WorkflowRun run(RunConclusion? c, DateTime updated) => WorkflowRun(
          id: 1,
          name: 'CI',
          runNumber: 7,
          headBranch: 'trunk',
          headSha: 'abcdef123',
          event: 'push',
          actor: 'alfin',
          status: c == null ? RunStatus.inProgress : RunStatus.completed,
          conclusion: c,
          createdAt: t0,
          updatedAt: updated,
          htmlUrl: Uri.parse('https://github.com/o/shop/actions/runs/1'),
        );
        Deployment deploy(DeploymentState s) => Deployment(
          id: 9,
          sha: 'abcdef123',
          ref: 'trunk',
          environment: 'prod',
          creator: 'alfin',
          state: s,
          source: DeploySource.runner,
          createdAt: t0,
          updatedAt: now,
        );
        RunnerHost host(DateTime seen, {List<QueuedJob> queued = const []}) => RunnerHost(
          id: 'h1',
          name: 'box',
          serverId: 's1',
          status: HostStatus(hostId: 'h1', hostName: 'box', updatedAt: seen, queuedJobs: queued),
        );
        final job = QueuedJob(
          repo: 'o/shop',
          runId: 1,
          jobId: 2,
          name: 'build',
          runnerClass: 'wp-ci',
          queuedAt: t0,
        );

        // First snapshots only seed.
        ci.runs.add([run(null, t0)]);
        ci.deploys.add([deploy(DeploymentState.inProgress)]);
        hosts.add([
          host(t0, queued: [job]),
        ]);
        await pumpEventQueue();
        expect(await center.watch().first, isEmpty);

        now = t0.add(const Duration(minutes: 20));
        ci.runs.add([run(RunConclusion.failure, now)]);
        ci.deploys.add([deploy(DeploymentState.failure)]);
        feed.checkHosts();
        await pumpEventQueue();
        final titles = (await center.watch().first).map((n) => n.title).toSet();
        expect(titles, {
          'CI failed on trunk',
          'Deploy of abcdef1 to prod failed',
          'Runner host box is offline',
        });
        expect(ci.branchReads, 1);

        // Back online with the job still waiting: the queue warning.
        hosts.add([
          host(now, queued: [job]),
        ]);
        await pumpEventQueue();
        final all = await center.watch().first;
        expect(all.map((n) => n.title), contains('build has been queued for 20 min'));
        expect(all, hasLength(4));
        expect(all.every((n) => n.category == NotificationCategory.pipelines), isTrue);

        // Everything off: unsubscribed.
        feed.setProjects(const []);
        await pumpEventQueue();
        expect(ci.watched, isEmpty);
        expect(hosts.hasListener, isFalse);
        await hosts.close();
      });

      test('hosts are not judged in the background or right after coming back', () async {
        var now = t0;
        final hosts = StreamController<List<RunnerHost>>.broadcast();
        final feed = PipelineNotifications(
          center: center,
          ci: _Ci(),
          hostRepo: _Hosts(hosts.stream),
          queueWait: () => const Duration(minutes: 15),
          clock: () => now,
          tick: const Duration(hours: 1),
        );
        addTearDown(feed.dispose);
        feed.setProjects(const [
          PipelineProject(projectId: 'shop', repo: RepoRef('o', 'shop'), enabled: true),
        ]);
        final h = RunnerHost(
          id: 'h1',
          name: 'box',
          serverId: 's1',
          status: HostStatus(hostId: 'h1', hostName: 'box', updatedAt: t0),
        );
        hosts.add([h]);
        await pumpEventQueue();
        feed.live = false;
        now = t0.add(const Duration(minutes: 30));
        feed.checkHosts();
        feed.live = true;
        feed.checkHosts();
        await pumpEventQueue();
        expect(await center.watch().first, isEmpty);
        now = now.add(const Duration(minutes: 1));
        feed.checkHosts();
        await pumpEventQueue();
        expect((await center.watch().first).single.title, 'Runner host box is offline');
        await hosts.close();
      });
    });
  });
}

class _Ci implements CiProvider {
  final runs = StreamController<List<WorkflowRun>>.broadcast();
  final deploys = StreamController<List<Deployment>>.broadcast();
  final watched = <String>{};
  var branchReads = 0;

  @override
  Stream<List<WorkflowRun>> watchRuns(String projectId) {
    watched.add(projectId);
    return runs.stream;
  }

  @override
  Stream<List<Deployment>> watchDeployments(String projectId) {
    late final StreamController<List<Deployment>> out;
    StreamSubscription<List<Deployment>>? sub;
    out = StreamController(
      onListen: () => sub = deploys.stream.listen(out.add),
      onCancel: () async {
        watched.remove(projectId);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Future<AppResult<String>> defaultBranch(String projectId) async {
    branchReads++;
    return const Ok('trunk');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Hosts implements RunnerHostRepo {
  _Hosts(this.stream);
  final Stream<List<RunnerHost>> stream;

  @override
  Stream<List<RunnerHost>> watchHosts() => stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
