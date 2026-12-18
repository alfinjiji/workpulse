import 'dart:async';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/settings_store.dart';

final _log = Logger('notifications');

/// Settings key of the last PR poll, shared by the app and the background check.
const kPrBaselineKey = 'notify.prBaseline';

/// Watches everything that can go wrong (or right) and posts it to the bell:
/// - PR polls (checks, reviews) and board poll diffs,
/// - board changes that ran out of retries, and notes sync errors,
/// - Docker's event stream (crashes, kills, OOM, restart loops),
/// - the resource meter (low disk on any mounted disk, low battery),
/// - a newer WorkPulse release (once per version).
///
/// Streams that the app already watches (PRs, resources, notes sync) come
/// in through [onPulls], [onResources] and [onNotes] so they poll once.
class NotificationSources {
  NotificationSources({
    required this.center,
    required this.me,
    required this.diskWarnPercent,
    this.batteryAlertPercent = _noBatteryAlert,
    this.ignoredMounts = _noMounts,
    Stream<BoardChange>? boardChanges,
    Stream<OutboxOp>? syncFailures,
    Stream<DockerEvent>? dockerEvents,
    this.baselines,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    void on<T>(Stream<T>? s, void Function(T) handle) {
      if (s == null) return;
      _subs.add(s.listen(handle, onError: (Object e) => _log.fine('source error: $e')));
    }

    on(boardChanges, (c) => _postAll([?boardNotification(c, _clock(), me: me())]));
    on(syncFailures, (op) => _postAll([outboxFailureNotification(op, _clock())]));
    on(dockerEvents, (e) => _postAll(_containers.handle(e)));
  }

  final NotificationCenter center;

  /// Where the last PR poll is kept across restarts (and shared with the
  /// background check); null: the first poll after a start stays quiet.
  final SettingsStore? baselines;

  /// The signed-in GitHub login, if known.
  final String? Function() me;
  final int Function() diskWarnPercent;
  final int Function() batteryAlertPercent;
  final List<String> Function() ignoredMounts;
  final DateTime Function() _clock;

  static int _noBatteryAlert() => 0;
  static List<String> _noMounts() => const [];

  final _subs = <StreamSubscription<Object?>>[];
  PullNotifier? _pulls;
  Future<void> _pullQueue = Future.value();
  final _containers = ContainerAlerts();
  final _disk = LowDiskAlarm();
  final _battery = LowBatteryAlarm();
  bool _notesFailing = false;

  /// Every PR poll (in order, one at a time: the baseline is read first).
  Future<void> onPulls(List<PullRequest> list) => _pullQueue = _pullQueue
      .then((_) => _onPulls(list))
      .catchError((Object e) => _log.warning('PR diff: $e'));

  Future<void> _onPulls(List<PullRequest> list) async {
    final pulls = _pulls ??= PullNotifier(baseline: await _readBaseline());
    pulls.me = me();
    _postAll(pulls.update(list, _clock()));
    await baselines?.write(kPrBaselineKey, pulls.baseline);
  }

  Future<Map<String, Object?>?> _readBaseline() async {
    final raw = await baselines?.read(kPrBaselineKey);
    return raw is Map ? raw.cast<String, Object?>() : null;
  }

  void onNotes(NotesSyncStatus s) {
    switch (s) {
      case NotesSyncError(:final message):
        if (_notesFailing) return;
        _notesFailing = true;
        final now = _clock();
        _postAll([
          AppNotification(
            id: 'notes-sync:${now.microsecondsSinceEpoch}',
            category: NotificationCategory.syncVault,
            title: "Notes didn't sync",
            body: message,
            at: now,
            actions: const [NotificationAction(id: 'notes', label: 'Open notes')],
          ),
        ]);
      case NotesSynced():
        _notesFailing = false;
      case NotesSyncOff() || NotesSyncing():
        break;
    }
  }

  /// Every update check. Posts once per version: [notified] reads and
  /// [markNotified] keeps the last version announced (across restarts), and
  /// a version the user [dismissed] from the sidebar stays quiet.
  Future<void> onRelease(
    Release? r, {
    required String current,
    required Future<String?> Function() notified,
    required Future<void> Function(String version) markNotified,
    String? dismissed,
  }) async {
    if (r == null || r.version == dismissed || r.version == _notifiedRelease) return;
    _notifiedRelease = r.version;
    if (await notified() == r.version) return;
    await markNotified(r.version);
    _postAll([updateNotification(r, current: current, now: _clock())]);
  }

  String? _notifiedRelease;

  void onResources(ResourceSnapshot s) {
    final b = s.battery;
    if (b != null) {
      final n = _battery.check(
        percent: b.percent,
        discharging: b.discharging,
        threshold: batteryAlertPercent(),
        now: _clock(),
        timeLeft: b.timeLeft,
      );
      if (n != null) _postAll([n]);
    }
    if (s.diskTotal == 0) return;
    _checkDisk(s.diskMount, s.diskFreeFraction * 100, s.diskTotal - s.diskUsed);
  }

  /// Every mounted disk, read every few minutes.
  void onMounts(List<MountUsage> mounts) {
    for (final m in mounts) {
      if (m.total <= 0) continue;
      _checkDisk(m.mount, m.freeFraction * 100, m.free);
    }
  }

  void _checkDisk(String mount, double freePercent, int freeBytes) {
    if (ignoredMounts().contains(mount)) return;
    final n = _disk.check(
      mount: mount,
      freePercent: freePercent,
      warnPercent: diskWarnPercent(),
      freeBytes: freeBytes,
      now: _clock(),
    );
    if (n != null) _postAll([n]);
  }

  void _postAll(List<AppNotification> list) {
    for (final n in list) {
      unawaited(center.post(n).catchError((Object e) => _log.warning('post failed: $e')));
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}

/// "WorkPulse 0.4.0 is available", opening the Update page.
AppNotification updateNotification(Release r, {required String current, required DateTime now}) =>
    AppNotification(
      id: 'update:${r.version}',
      category: NotificationCategory.updates,
      title: 'WorkPulse ${r.version} is available',
      body: 'You have $current.${r.prerelease ? ' This is a pre-release.' : ''}',
      at: now,
      actions: const [NotificationAction(id: 'update', label: "What's new")],
    );

/// Pipeline notifications ([PipelineAlerts]): failed runs on the default
/// branch and finished deployments of the [projects] with pipelines on, and
/// runner hosts that went offline or have a job waiting too long.
///
/// Long queues come from the hosts' `queuedJobs` (`queuedAt` is when the
/// agent saw the job waiting for one of its slots), the same source as the
/// Runs view's queue; jobs no host has picked up yet are covered by the
/// host-offline notification instead.
///
/// Subscribing keeps the feeds polling. Hosts are only judged while [live]
/// (the app is in the foreground, where their `status.json` is read) and
/// [settle] after it came back, so a host doesn't look offline just because
/// nobody read it.
class PipelineNotifications {
  PipelineNotifications({
    required this.center,
    required this.ci,
    required this.hostRepo,
    required this.queueWait,
    DateTime Function()? clock,
    this.tick = const Duration(seconds: 30),
    this.settle = const Duration(minutes: 1),
    PipelineAlerts? alerts,
  }) : _clock = clock ?? DateTime.now,
       _alerts = alerts ?? PipelineAlerts();

  final NotificationCenter center;
  final CiProvider ci;
  final RunnerHostRepo hostRepo;

  /// Settings → Notifications → queue wait.
  final Duration Function() queueWait;

  /// How often hosts are judged again between snapshots (offline and queue
  /// times grow without new data).
  final Duration tick;
  final Duration settle;
  final DateTime Function() _clock;
  final PipelineAlerts _alerts;

  final _projects = <String, _ProjectFeed>{};
  Map<String, String> _projectOfRepo = const {};
  StreamSubscription<List<RunnerHost>>? _hostsSub;
  List<RunnerHost>? _hosts;
  Timer? _timer;
  bool _live = true;
  DateTime? _liveSince;

  /// The projects with pipelines on (empty: everything off). Subscribes to
  /// new ones and drops the rest; hosts are watched while any is on.
  void setProjects(List<PipelineProject> projects) {
    final on = {for (final p in projects.where((p) => p.enabled)) p.projectId: p};
    _projectOfRepo = {for (final p in on.values) p.repo.fullName.toLowerCase(): p.projectId};
    for (final id in _projects.keys.where((id) => !on.containsKey(id)).toList()) {
      unawaited(_projects.remove(id)!.cancel());
      _alerts.forgetProject(id);
    }
    for (final id in on.keys) {
      _projects.putIfAbsent(id, () => _ProjectFeed(id, this));
    }
    if (on.isEmpty) {
      unawaited(_stopHosts());
    } else if (_hostsSub == null) {
      _hostsSub = hostRepo.watchHosts().listen((h) {
        _hosts = h;
        checkHosts();
      }, onError: (Object e) => _log.fine('hosts error: $e'));
      _timer = Timer.periodic(tick, (_) => checkHosts());
    }
  }

  /// Whether the app is in the foreground.
  set live(bool v) {
    if (v == _live) return;
    _live = v;
    _liveSince = v ? _clock() : null;
  }

  /// Judges the last hosts snapshot now (also every [tick]).
  void checkHosts() {
    final hosts = _hosts;
    if (hosts == null || !_live) return;
    final now = _clock();
    if (_liveSince case final since? when now.difference(since) < settle) return;
    _post(_alerts.hosts(hosts, projectOfRepo: _projectOfRepo, queueWait: queueWait(), now: now));
  }

  Future<void> _stopHosts() async {
    _timer?.cancel();
    _timer = null;
    final sub = _hostsSub;
    _hostsSub = null;
    _hosts = null;
    _alerts.forgetHosts();
    await sub?.cancel();
  }

  void _post(List<AppNotification> list) {
    for (final n in list) {
      unawaited(center.post(n).catchError((Object e) => _log.warning('post failed: $e')));
    }
  }

  Future<void> dispose() async {
    for (final f in _projects.values) {
      await f.cancel();
    }
    _projects.clear();
    await _stopHosts();
  }
}

/// One project's runs and deployments. Its default branch is read once
/// (and again only after a failed read); runs wait for it.
class _ProjectFeed {
  _ProjectFeed(this.projectId, this.owner) {
    final on = owner._post;
    _subs
      ..add(owner.ci.watchRuns(projectId).listen(_onRuns, onError: (Object e) => _log.fine('runs error: $e')))
      ..add(
        owner.ci
            .watchDeployments(projectId)
            .listen(
              (d) => on(owner._alerts.deployments(projectId, d, owner._clock())),
              onError: (Object e) => _log.fine('deployments error: $e'),
            ),
      );
  }

  final String projectId;
  final PipelineNotifications owner;
  final _subs = <StreamSubscription<Object?>>[];
  Future<String?>? _branch;
  var _cancelled = false;

  Future<void> _onRuns(List<WorkflowRun> runs) async {
    final branch = await (_branch ??= owner.ci.defaultBranch(projectId).then((r) => r.valueOrNull));
    if (branch == null) {
      _branch = null;
      return;
    }
    if (_cancelled) return;
    owner._post(owner._alerts.runs(projectId, runs, defaultBranch: branch, now: owner._clock()));
  }

  Future<void> cancel() async {
    _cancelled = true;
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
