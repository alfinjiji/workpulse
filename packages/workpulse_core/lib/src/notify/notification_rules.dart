import '../models/docker.dart';
import '../models/github.dart';
import '../models/notification.dart';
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

/// Diffs successive PR polls. The first poll is the baseline and notifies
/// nothing. For the user's own PRs ([me]; every PR when unknown): checks
/// failing or passing, approved, changes requested. For other people's:
/// a PR that newly waits for review.
class PullNotifier {
  PullNotifier({this.me});

  /// The signed-in GitHub login.
  String? me;
  Map<String, PullRequest>? _last;

  List<AppNotification> update(List<PullRequest> pulls, DateTime now) {
    final last = _last;
    _last = {for (final p in pulls) p.id: p};
    if (last == null) return const [];
    final out = <AppNotification>[];
    for (final p in pulls) {
      if (p.state == PrState.merged || p.state == PrState.closed) continue;
      final old = last[p.id];
      final mine = me == null || p.author.toLowerCase() == me!.toLowerCase();
      AppNotification note(String kind, String title, String body) => AppNotification(
        id: _id('pr-$kind', p.id, now),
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
            old != null && old.state == PrState.open && old.reviewDecision == ReviewDecision.reviewRequired;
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
      if (p.reviewDecision != old.reviewDecision) {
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
    id: _id('board-${c.kind.name}', item.id, now),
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
    id: _id('outbox', op.id, now),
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
      category: NotificationCategory.containers,
      title: 'Low disk space on $mount',
      body:
          '${formatBytes(freeBytes)} free (${freePercent.toStringAsFixed(0)}%). Clean up Docker data in Usage.',
      at: now,
      subject: mount,
      actions: const [NotificationAction(id: 'usage', label: 'Clean up')],
    );
  }
}
