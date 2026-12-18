import '../models/docker.dart';
import '../models/github.dart';
import '../models/notification.dart';
import '../models/pipelines.dart';
import '../models/system.dart';
import '../sync/board_sync.dart';
import '../sync/outbox.dart';

/// Turns what the pollers and Docker see into [AppNotification]s. Pure: the
/// caller passes the time and keeps one instance per source.

const _openPr = NotificationAction(id: 'open-pr', label: 'Open PR');
const _logs = NotificationAction(id: 'logs', label: 'Logs');
const _restart = NotificationAction(id: 'restart', label: 'Restart');
const _retry = NotificationAction(id: 'retry', label: 'Retry now');

String _id(String kind, String key, DateTime at) => '$kind:$key:${at.microsecondsSinceEpoch}';

/// What [PullNotifier] remembers of a PR between polls (and restarts).
typedef PullMark = ({String author, PrState state, ReviewDecision review, ChecksState checks, String head});

PullMark _mark(PullRequest p) => (
  author: p.author,
  state: p.state,
  review: p.reviewDecision,
  checks: p.checks,
  head: p.headRefOid ?? '${p.updatedAt.microsecondsSinceEpoch}',
);

/// Diffs successive PR polls. The first poll is the baseline and notifies
/// nothing, unless a saved [baseline] is passed in (the background check,
/// or a restart): then changes since that save notify. Ids are stable per
/// PR, head commit and outcome, so two pollers never post the same event twice. For the user's own PRs ([me]; every PR when unknown): checks
/// failing or passing, approved, changes requested. For other people's:
/// a PR that newly waits for review.
class PullNotifier {
  PullNotifier({this.me, Map<String, Object?>? baseline})
    : _last = baseline == null ? null : decode(baseline);

  /// The signed-in GitHub login.
  String? me;
  Map<String, PullMark>? _last;

  /// The last poll, to save and pass back as `baseline`; null before one.
  Map<String, Object?>? get baseline => _last == null
      ? null
      : {
          'v': 1,
          'prs': {
            for (final e in _last!.entries)
              e.key: [
                e.value.author,
                e.value.state.name,
                e.value.review.name,
                e.value.checks.name,
                e.value.head,
              ],
          },
        };

  static Map<String, PullMark>? decode(Map<String, Object?> json) {
    if (json['v'] != 1 || json['prs'] is! Map) return null;
    final out = <String, PullMark>{};
    for (final MapEntry(:key, :value) in (json['prs']! as Map).entries) {
      if (value is! List || value.length != 5 || value.any((v) => v is! String)) continue;
      final [author, state, review, checks, head] = value.cast<String>();
      final st = PrState.values.asNameMap()[state];
      final rv = ReviewDecision.values.asNameMap()[review];
      final ck = ChecksState.values.asNameMap()[checks];
      if (st == null || rv == null || ck == null) continue;
      out['$key'] = (author: author, state: st, review: rv, checks: ck, head: head);
    }
    return out;
  }

  List<AppNotification> update(List<PullRequest> pulls, DateTime now) {
    final last = _last;
    _last = {for (final p in pulls) p.id: _mark(p)};
    if (last == null) return const [];
    final out = <AppNotification>[];
    for (final p in pulls) {
      if (p.state == PrState.merged || p.state == PrState.closed) continue;
      final old = last[p.id];
      final mine = me == null || p.author.toLowerCase() == me!.toLowerCase();
      AppNotification note(String kind, String title, String body) => AppNotification(
        id: 'pr-$kind:${p.id}:${_mark(p).head}:${kind == 'checks' ? p.checks.name : p.reviewDecision.name}',
        category: NotificationCategory.pullRequests,
        title: title,
        body: body,
        at: now,
        projectId: p.projectId,
        subject: p.htmlUrl.toString(),
        actions: const [_openPr],
      );
      if (!mine) {
        final waiting = p.state == PrState.open && p.reviewDecision == ReviewDecision.reviewRequired;
        final wasWaiting =
            old != null && old.state == PrState.open && old.review == ReviewDecision.reviewRequired;
        if (waiting && !wasWaiting) {
          out.add(note('review', 'Review requested on PR #${p.number}', '${p.title} · by ${p.author}'));
        }
        continue;
      }
      if (old == null) continue;
      if (p.checks != old.checks) {
        if (p.checks == ChecksState.failure) {
          final failing = p.checkRuns.where((c) => c.state == ChecksState.failure).map((c) => c.name);
          out.add(
            note(
              'checks',
              'Checks failed on PR #${p.number}',
              [p.title, if (failing.isNotEmpty) '${failing.join(', ')} failed'].join(' · '),
            ),
          );
        } else if (p.checks == ChecksState.success && old.checks != ChecksState.none) {
          out.add(note('checks', 'Checks passed on PR #${p.number}', p.title));
        }
      }
      if (p.reviewDecision != old.review) {
        switch (p.reviewDecision) {
          case ReviewDecision.approved:
            out.add(note('approved', 'PR #${p.number} approved', '${p.title} is ready to merge.'));
          case ReviewDecision.changesRequested:
            out.add(note('changes', 'Changes requested on PR #${p.number}', p.title));
          case ReviewDecision.none || ReviewDecision.reviewRequired:
            break;
        }
      }
    }
    return out;
  }
}

/// A board change someone else made: new issues, moves, and cards newly
/// assigned to [me]. Other edits are left to the board itself.
AppNotification? boardNotification(BoardChange c, DateTime now, {String? me}) {
  final item = c.item;
  final ref = item.number == null ? '"${item.title}"' : '#${item.number}';
  final onBoard = c.boardTitle.isEmpty ? '' : ' on ${c.boardTitle}';
  bool assignedToMe(List<String> list) => me != null && list.any((a) => a.toLowerCase() == me.toLowerCase());
  final newlyMine = assignedToMe(item.assignees) && !assignedToMe(c.before?.assignees ?? const []);

  final String title;
  switch (c.kind) {
    case BoardChangeKind.added:
      if (item.isDraft) return null;
      title = newlyMine ? '$ref assigned to you' : 'New ${_kindName(item.kind)} $ref$onBoard';
    case BoardChangeKind.moved:
      title = '$ref moved to ${c.statusName ?? 'another column'}';
    case BoardChangeKind.edited:
      if (!c.fields.contains('assignees') || !newlyMine) return null;
      title = '$ref assigned to you';
    case BoardChangeKind.removed || BoardChangeKind.linkedPr:
      return null;
  }
  return AppNotification(
    // Stable per item version: the app and the background check agree.
    id: 'board-${c.kind.name}:${item.id}:${item.updatedAt.microsecondsSinceEpoch}',
    category: NotificationCategory.board,
    title: title,
    body: item.number == null ? c.boardTitle : item.title,
    at: now,
    projectId: c.projectId,
    subject: item.id,
  );
}

String _kindName(BoardItemKind k) => switch (k) {
  BoardItemKind.pullRequest => 'pull request',
  _ => 'issue',
};

/// Container trouble from Docker's event stream:
/// - a container dies on its own (not after `docker stop` / compose down),
/// - the kernel kills it for running out of memory,
/// - it keeps restarting ([loopCount] exits within [loopWindow]): one
///   notification for the loop instead of one per exit.
class ContainerAlerts {
  ContainerAlerts({this.loopCount = 3, this.loopWindow = const Duration(minutes: 10)});
  final int loopCount;
  final Duration loopWindow;

  final _stopping = <String>{};
  final _oomAt = <String, DateTime>{};
  final _exits = <String, List<DateTime>>{};
  final _loopAlertAt = <String, DateTime>{};

  List<AppNotification> handle(DockerEvent e) {
    final id = e.containerId;
    switch (e.kind) {
      case DockerEventKind.kill:
        // `docker stop` and compose down start with SIGTERM.
        if (e.signal == 15) _stopping.add(id);
        return const [];
      case DockerEventKind.oom:
        _oomAt[id] = e.at;
        return [_note(e, 'oom', '${_name(e)} ran out of memory', 'The kernel killed it (exit code 137).')];
      case DockerEventKind.die:
        return _die(e);
      case DockerEventKind.start ||
          DockerEventKind.stop ||
          DockerEventKind.restart ||
          DockerEventKind.healthUnhealthy:
        return const [];
    }
  }

  List<AppNotification> _die(DockerEvent e) {
    final id = e.containerId;
    if (_stopping.remove(id)) return const [];
    final exits = (_exits[id] ??= [])
      ..add(e.at)
      ..removeWhere((t) => e.at.difference(t) > loopWindow);
    final loopAt = _loopAlertAt[id];
    final inLoop = loopAt != null && e.at.difference(loopAt) <= loopWindow;
    final code = e.exitCode == null ? '' : 'Exited with code ${e.exitCode}.';
    if (exits.length >= loopCount && !inLoop) {
      _loopAlertAt[id] = e.at;
      return [_note(e, 'loop', '${_name(e)} restarted ${exits.length} times', code)];
    }
    if (inLoop) return const [];
    final oom = _oomAt.remove(id);
    if (oom != null && e.at.difference(oom) < const Duration(seconds: 30)) return const [];
    if (e.exitCode == 0 || e.exitCode == 143) return const [];
    return [
      _note(
        e,
        'die',
        e.exitCode == 137 ? '${_name(e)} was killed' : '${_name(e)} stopped unexpectedly',
        code,
      ),
    ];
  }

  static String _name(DockerEvent e) => e.containerName.isNotEmpty
      ? e.containerName
      : e.containerId.substring(0, e.containerId.length.clamp(0, 12));

  AppNotification _note(DockerEvent e, String kind, String title, String body) => AppNotification(
    id: _id('container-$kind', e.containerId, e.at),
    category: NotificationCategory.containers,
    title: title,
    body: [if (body.isNotEmpty) body, if (e.project.isNotEmpty) 'Project ${e.project}'].join(' · '),
    at: e.at,
    subject: e.containerId,
    actions: const [_logs, _restart],
  );
}

/// A queued board change gave up after its retries.
AppNotification outboxFailureNotification(OutboxOp op, DateTime now) {
  final base = (op.payload['base'] as Map?) ?? (op.payload['task'] as Map?) ?? const {};
  final title = base['title'] as String? ?? '';
  final what = switch (op.type) {
    OutboxOpType.moveItem => 'Move',
    OutboxOpType.createIssue || OutboxOpType.createDraft => 'New task',
    OutboxOpType.editItem => 'Edit',
    _ => 'Change',
  };
  return AppNotification(
    id: 'outbox:${op.id}', // once per lost change
    category: NotificationCategory.syncVault,
    title: title.isEmpty ? "$what didn't sync" : "$what of \"$title\" didn't sync",
    body: op.lastError ?? 'GitHub could not be reached.',
    at: now,
    projectId: op.projectId,
    subject: op.itemId,
    actions: const [_retry],
  );
}

/// Warns once when free space on a disk drops below the threshold, and
/// again only after it has recovered by [hysteresis] percentage points.
class LowDiskAlarm {
  LowDiskAlarm({this.hysteresis = 2});
  final int hysteresis;
  final _low = <String>{};

  /// [freePercent] and [warnPercent] are 0–100. A [warnPercent] of 0 turns
  /// the warning off.
  AppNotification? check({
    required String mount,
    required double freePercent,
    required int warnPercent,
    required int freeBytes,
    required DateTime now,
  }) {
    if (warnPercent <= 0) {
      _low.remove(mount);
      return null;
    }
    if (freePercent >= warnPercent + hysteresis) _low.remove(mount);
    if (freePercent >= warnPercent || _low.contains(mount)) return null;
    _low.add(mount);
    return AppNotification(
      id: _id('disk', mount, now),
      category: NotificationCategory.system,
      title: 'Low disk space on $mount',
      body:
          '${formatBytes(freeBytes)} free (${freePercent.toStringAsFixed(0)}%). Free some up on the System page.',
      at: now,
      subject: mount,
      actions: const [NotificationAction(id: 'usage', label: 'Clean up')],
    );
  }
}

/// Warns once when the battery drops below the threshold while unplugged,
/// and again only after it charged or rose [hysteresis] points above it.
class LowBatteryAlarm {
  LowBatteryAlarm({this.hysteresis = 5});
  final int hysteresis;
  bool _warned = false;

  /// A [threshold] of 0 turns the warning off.
  AppNotification? check({
    required int percent,
    required bool discharging,
    required int threshold,
    required DateTime now,
    Duration? timeLeft,
  }) {
    if (threshold <= 0 || !discharging) {
      _warned = false;
      return null;
    }
    if (percent >= threshold + hysteresis) _warned = false;
    if (percent >= threshold || _warned) return null;
    _warned = true;
    final left = timeLeft == null ? '' : ' About ${_hm(timeLeft)} left.';
    return AppNotification(
      id: _id('battery', '$percent', now),
      category: NotificationCategory.system,
      title: 'Battery at $percent%',
      body: 'Plug in soon.$left',
      at: now,
      actions: const [NotificationAction(id: 'usage', label: 'Details')],
    );
  }

  static String _hm(Duration d) =>
      d.inMinutes < 60 ? '${d.inMinutes} min' : '${d.inHours} h ${d.inMinutes % 60} min';
}

/// "Auto-clean freed 3.2 GB".
AppNotification autoCleanNotification(int freed, DateTime now) => AppNotification(
  id: _id('autoclean', '$freed', now),
  category: NotificationCategory.system,
  title: 'Auto-clean freed ${formatBytes(freed)}',
  body: 'Caches, Trash and unused Docker data. Change the schedule in Settings › System.',
  at: now,
  actions: const [NotificationAction(id: 'usage', label: 'Details')],
);

/// The latest scheduled auto-clean time at or before [now] (weekly, on
/// [weekday] 1–7 at [hour]).
DateTime lastAutoCleanSlot(DateTime now, {required int weekday, required int hour}) {
  var slot = DateTime(now.year, now.month, now.day, hour);
  slot = slot.subtract(Duration(days: (now.weekday - weekday) % 7));
  if (slot.isAfter(now)) slot = slot.subtract(const Duration(days: 7));
  return slot;
}

/// Whether a run is due: the latest slot passed after [lastRun] (a missed
/// run while the laptop slept or the app was closed is caught up). Never
/// due before the first run is recorded, so a fresh install doesn't clean
/// at once.
bool autoCleanDue({
  required DateTime? lastRun,
  required DateTime now,
  required int weekday,
  required int hour,
}) {
  if (lastRun == null) return false;
  return lastRun.isBefore(lastAutoCleanSlot(now, weekday: weekday, hour: hour));
}

/// Opens the Deployments screen (also what a click on a pipeline
/// notification does).
const kOpenDeploymentsAction = NotificationAction(id: 'deployments', label: 'Open Deployments');

/// A host counts as down for a notification once it has been offline this long.
const kHostOfflineAlertAfter = Duration(minutes: 5);

/// Pipeline trouble (and finished deploys), from successive snapshots of a
/// project's runs and deployments and of the runner hosts:
/// - a run on the repo's default branch fails ([runs]),
/// - a deployment succeeds or fails ([deployments]),
/// - a host has been offline for [hostOfflineAfter] ([hosts]),
/// - a job has waited longer than the queue limit for a WorkPulse slot
///   ([hosts], from the hosts' `queuedJobs`).
///
/// Each fires once per state change: the first snapshot of each feed only
/// records state, the same state never fires twice, and a new failure
/// (a re-run that fails again, a host that came back and went away again)
/// fires again. Pure: the caller passes the time.
class PipelineAlerts {
  PipelineAlerts({this.hostOfflineAfter = kHostOfflineAlertAfter});
  final Duration hostOfflineAfter;

  final _runs = <String, _Seen<int, String>>{};
  final _deploys = <String, _Seen<int, DeploymentState>>{};
  Map<String, bool>? _hostDown;
  final _offlineSince = <String, DateTime>{};
  Set<String>? _longQueued;

  /// Forgets [projectId]'s runs and deployments: its next snapshots seed again.
  void forgetProject(String projectId) {
    _runs.remove(projectId);
    _deploys.remove(projectId);
  }

  /// Forgets the hosts and the queue: the next [hosts] call seeds again.
  void forgetHosts() {
    _hostDown = null;
    _offlineSince.clear();
    _longQueued = null;
  }

  /// [list] is the project's recent runs (deploy runs excluded, as
  /// `CiProvider.watchRuns` gives them); [defaultBranch] the repo's.
  List<AppNotification> runs(
    String projectId,
    List<WorkflowRun> list, {
    required String defaultBranch,
    required DateTime now,
  }) {
    final seen = _runs[projectId];
    _runs[projectId] = _Seen({for (final r in list) r.id: _runState(r)}, seen?.since ?? now, seen);
    if (seen == null) return const [];
    return [
      for (final r in list)
        if (r.isFailed &&
            r.headBranch == defaultBranch &&
            r.event != 'pull_request' &&
            seen.changed(r.id, _runState(r), r.updatedAt))
          AppNotification(
            id: 'pipeline-run:$projectId:${r.id}:${r.updatedAt.microsecondsSinceEpoch}',
            category: NotificationCategory.pipelines,
            title: '${r.name.isEmpty ? 'Workflow' : r.name} failed on $defaultBranch',
            body: [
              '#${r.runNumber}',
              r.displayTitle ?? r.shortSha,
              if (r.actor.isNotEmpty) 'by ${r.actor}',
            ].join(' · '),
            at: now,
            projectId: projectId,
            subject: r.htmlUrl.toString(),
            actions: const [kOpenDeploymentsAction],
          ),
    ];
  }

  static String _runState(WorkflowRun r) => r.isFailed ? 'failed' : r.conclusion?.json ?? r.status.json;

  /// [list] is the project's recent deployments with their latest status.
  List<AppNotification> deployments(String projectId, List<Deployment> list, DateTime now) {
    final seen = _deploys[projectId];
    _deploys[projectId] = _Seen({for (final d in list) d.id: d.state}, seen?.since ?? now, seen);
    if (seen == null) return const [];
    return [
      for (final d in list)
        if ((d.state == DeploymentState.success || d.state.isFailure) &&
            seen.changed(d.id, d.state, d.updatedAt))
          AppNotification(
            id: 'pipeline-deploy:$projectId:${d.id}:${d.state.json}',
            category: NotificationCategory.pipelines,
            title: d.state == DeploymentState.success
                ? 'Deployed ${d.shortSha} to ${d.environment}'
                : 'Deploy of ${d.shortSha} to ${d.environment} failed',
            body: [
              if (d.ref.isNotEmpty && d.ref != d.sha) d.ref,
              if (d.creator.isNotEmpty) 'by ${d.creator}',
              if (d.description case final s? when s.isNotEmpty) s,
            ].join(' · '),
            at: now,
            projectId: projectId,
            subject: (d.logUrl ?? d.environmentUrl)?.toString(),
            actions: const [kOpenDeploymentsAction],
          ),
    ];
  }

  /// [projectOfRepo] maps the repos of the projects with pipelines on
  /// (`owner/name`, lower case) to their project ids: only their queued jobs
  /// count. Jobs on offline hosts are skipped (their queue is stale; the
  /// host's own notification covers them). A [queueWait] of zero turns the
  /// queue warning off.
  List<AppNotification> hosts(
    List<RunnerHost> list, {
    required Map<String, String> projectOfRepo,
    required Duration queueWait,
    required DateTime now,
  }) {
    final out = <AppNotification>[];
    final lastDown = _hostDown;
    final down = <String, bool>{};
    for (final h in list) {
      final offline = h.health(now) == HostHealth.offline;
      if (!offline) {
        _offlineSince.remove(h.id);
      } else {
        _offlineSince.putIfAbsent(h.id, () => now);
      }
      final since = h.status?.lastSeen ?? _offlineSince[h.id];
      final isDown = offline && since != null && now.difference(since) >= hostOfflineAfter;
      down[h.id] = isDown;
      // A host first seen now seeds like the first snapshot.
      final was = lastDown?[h.id] ?? isDown;
      if (isDown && !was) {
        out.add(
          AppNotification(
            id: 'pipeline-host:${h.id}:${since.microsecondsSinceEpoch}',
            category: NotificationCategory.pipelines,
            title: 'Runner host ${h.name} is offline',
            body: [
              'Not seen for ${_ago(now.difference(since))}',
              if (h.readError case final e? when e.isNotEmpty) e,
            ].join(' · '),
            at: now,
            subject: h.id,
            actions: const [kOpenDeploymentsAction],
          ),
        );
      }
    }
    _offlineSince.removeWhere((id, _) => !down.containsKey(id));
    _hostDown = down;

    final lastLong = _longQueued;
    final long = <String>{};
    for (final h in list) {
      if (h.health(now) == HostHealth.offline) continue;
      for (final q in h.status?.queuedJobs ?? const <QueuedJob>[]) {
        final projectId = projectOfRepo[q.repo.toLowerCase()];
        if (projectId == null || queueWait <= Duration.zero || q.waited(now) < queueWait) continue;
        final key = '${q.repo.toLowerCase()}#${q.jobId}';
        if (!long.add(key) || lastLong == null || lastLong.contains(key)) continue;
        out.add(
          AppNotification(
            id: 'pipeline-queue:$key',
            category: NotificationCategory.pipelines,
            title: '${q.name.isEmpty ? 'A job' : q.name} has been queued for ${_ago(q.waited(now))}',
            body: [
              q.repo,
              'waiting for ${q.runnerClass.isEmpty ? 'a runner' : q.runnerClass} on ${h.name}',
              if (q.reason case final r? when r.isNotEmpty) r,
            ].join(' · '),
            at: now,
            projectId: projectId,
            subject: '${q.runId}',
            actions: const [kOpenDeploymentsAction],
          ),
        );
      }
    }
    _longQueued = long;
    return out;
  }

  static String _ago(Duration d) =>
      d.inHours >= 1 ? '${d.inHours} h ${d.inMinutes % 60} min' : '${d.inMinutes} min';
}

/// The last state of each item of a feed. [since] is when the feed was
/// first seen: an item that first appears later fires only if it changed
/// after that (not an old one scrolling into the list).
class _Seen<K, S> {
  _Seen(this.states, this.since, _Seen<K, S>? previous) {
    // Keep what dropped out of the list for a while, so it can't fire again
    // if it comes back unchanged.
    if (previous != null) {
      for (final e in previous.states.entries) {
        if (states.length >= 500) break;
        states.putIfAbsent(e.key, () => e.value);
      }
    }
  }
  final Map<K, S> states;
  final DateTime since;

  bool changed(K id, S state, DateTime updatedAt) {
    if (!states.containsKey(id)) return !updatedAt.isBefore(since);
    return states[id] != state;
  }
}
