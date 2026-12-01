import 'dart:async';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('notifications');

/// Watches everything that can go wrong (or right) and posts it to the bell:
/// - PR polls (checks, reviews) and board poll diffs,
/// - board changes that ran out of retries, and notes sync errors,
/// - Docker's event stream (crashes, kills, OOM, restart loops),
/// - the resource meter (low disk).
///
/// Streams that the app already watches (PRs, resources, notes sync) come
/// in through [onPulls], [onResources] and [onNotes] so they poll once.
class NotificationSources {
  NotificationSources({
    required this.center,
    required this.me,
    required this.diskWarnPercent,
    Stream<BoardChange>? boardChanges,
    Stream<OutboxOp>? syncFailures,
    Stream<DockerEvent>? dockerEvents,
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

  /// The signed-in GitHub login, if known.
  final String? Function() me;
  final int Function() diskWarnPercent;
  final DateTime Function() _clock;

  final _subs = <StreamSubscription<Object?>>[];
  final _pulls = PullNotifier();
  final _containers = ContainerAlerts();
  final _disk = LowDiskAlarm();
  bool _notesFailing = false;

  /// Every PR poll.
  void onPulls(List<PullRequest> list) {
    _pulls.me = me();
    _postAll(_pulls.update(list, _clock()));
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

  void onResources(ResourceSnapshot s) {
    if (s.diskTotal == 0) return;
    final n = _disk.check(
      mount: s.diskMount,
      freePercent: s.diskFreeFraction * 100,
      warnPercent: diskWarnPercent(),
      freeBytes: s.diskTotal - s.diskUsed,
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
