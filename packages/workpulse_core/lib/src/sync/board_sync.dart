import 'package:meta/meta.dart';

import '../models/github.dart';
import 'outbox.dart';

/// Builds and reads the payloads of board ops, and applies queued ops on
/// top of the last board GitHub sent (the optimistic view).
abstract final class BoardOps {
  /// The item as the user saw it when they changed it. GitHub wins when its
  /// copy is newer than this (see [checkConflict]).
  static Map<String, Object?> base(BoardItem item) => {
    'updatedAt': item.updatedAt.toUtc().toIso8601String(),
    'statusOptionId': item.statusOptionId,
    'title': item.title,
    'body': item.body,
    'labels': item.labels,
    'assignees': item.assignees,
    'kind': item.kind.name,
  };

  static Map<String, Object?> move(
    String projectId,
    BoardItem item,
    String toStatusOptionId, {
    CardPosition? position,
  }) => {
    'projectId': projectId,
    'itemId': item.id,
    'statusOptionId': toStatusOptionId,
    if (position != null) 'position': {'afterId': position.afterId},
    'base': base(item),
  };

  /// The manual-order change a move carries, if any.
  static CardPosition? positionOf(Map<String, Object?> payload) => switch (payload['position']) {
    final Map<Object?, Object?> m => CardPosition.after(m['afterId'] as String?),
    _ => null,
  };

  /// [items] with [id] moved to [position] (unchanged if [id] is missing; to
  /// the end if the card it goes after is missing).
  static List<BoardItem> place(List<BoardItem> items, String id, CardPosition position) {
    final i = items.indexWhere((x) => x.id == id);
    if (i < 0 || position.afterId == id) return items;
    final out = [...items];
    final card = out.removeAt(i);
    if (position.afterId == null) return out..insert(0, card);
    final after = out.indexWhere((x) => x.id == position.afterId);
    return out..insert(after < 0 ? out.length : after + 1, card);
  }

  static Map<String, Object?> edit(String projectId, BoardItem item, TaskPatch patch) => {
    'projectId': projectId,
    'itemId': item.id,
    'patch': patch.toJson(),
    'base': base(item),
  };

  static Map<String, Object?> convert(String projectId, BoardItem item) => {
    'projectId': projectId,
    'itemId': item.id,
    'base': base(item),
  };

  static Map<String, Object?> create(String projectId, String localId, NewTask task) => {
    'projectId': projectId,
    'itemId': localId,
    'task': {
      'title': task.title.trim(),
      'body': task.body,
      'statusOptionId': task.statusOptionId,
      'labels': task.labels,
      if (task.optionalLabels.isNotEmpty) 'optionalLabels': task.optionalLabels,
      'assignees': task.assignees,
      if (task.repo != null) 'repo': task.repo!.fullName,
    },
  };

  /// Unsent edits of one card merge; the original base is kept.
  static Map<String, Object?> mergeEdit(Map<String, Object?> older, Map<String, Object?> newer) => {
    ...older,
    'patch': patchOf(older).merge(patchOf(newer)).toJson(),
  };

  static TaskPatch patchOf(Map<String, Object?> payload) =>
      TaskPatch.fromJson((payload['patch'] as Map<Object?, Object?>?)?.cast<String, Object?>() ?? const {});

  static NewTask taskOf(Map<String, Object?> payload, {required bool draft}) {
    final t = (payload['task'] as Map<Object?, Object?>?)?.cast<String, Object?>() ?? const {};
    return NewTask(
      title: t['title'] as String? ?? '',
      body: t['body'] as String? ?? '',
      statusOptionId: t['statusOptionId'] as String? ?? '',
      asDraft: draft,
      labels: (t['labels'] as List<Object?>?)?.cast<String>() ?? const [],
      optionalLabels: (t['optionalLabels'] as List<Object?>?)?.cast<String>() ?? const [],
      assignees: (t['assignees'] as List<Object?>?)?.cast<String>() ?? const [],
      repo: RepoRef.parse(t['repo'] as String?),
    );
  }

  static Map<String, Object?>? baseOf(OutboxOp op) =>
      (op.payload['base'] as Map<Object?, Object?>?)?.cast<String, Object?>();

  static DateTime? baseUpdatedAt(OutboxOp op) => DateTime.tryParse(baseOf(op)?['updatedAt'] as String? ?? '');

  /// Message under a card whose change failed.
  static String failureText(OutboxOpType t) => switch (t) {
    OutboxOpType.moveItem => "Move didn't sync to GitHub",
    OutboxOpType.createIssue => "Issue wasn't created on GitHub",
    OutboxOpType.createDraft => "Draft wasn't added on GitHub",
    OutboxOpType.editItem => "Edit didn't sync to GitHub",
    OutboxOpType.convertDraft => "Convert didn't sync to GitHub",
  };

  /// Applies one op to [item] (null for a create, which makes the item).
  static BoardItem? applyOne(OutboxOp op, BoardItem? item) {
    final state = op.failed ? SyncState.failed : SyncState.syncing;
    final error = op.failed ? failureText(op.type) : null;
    switch (op.type) {
      case OutboxOpType.moveItem:
        return item?.copyWith(
          statusOptionId: op.payload['statusOptionId'] as String?,
          syncState: state,
          syncError: error,
        );
      case OutboxOpType.editItem:
        if (item == null) return null;
        return patchOf(op.payload).applyTo(item).copyWith(syncState: state, syncError: error);
      case OutboxOpType.convertDraft:
        return item?.copyWith(kind: BoardItemKind.issue, syncState: state, syncError: error);
      case OutboxOpType.createIssue || OutboxOpType.createDraft:
        final draft = op.type == OutboxOpType.createDraft;
        final t = taskOf(op.payload, draft: draft);
        return BoardItem(
          id: op.itemId,
          kind: draft ? BoardItemKind.draft : BoardItemKind.issue,
          number: op.payload['issueNumber'] as int?,
          title: t.title,
          body: t.body,
          statusOptionId: t.statusOptionId,
          labels: draft ? const [] : t.labels,
          assignees: t.assignees,
          updatedAt: op.createdAt,
          syncState: state,
          syncError: error,
        );
    }
  }

  /// The board as the user should see it: GitHub's copy plus every queued
  /// op, in order. New local cards go at the bottom, where GitHub puts them.
  static Board apply(Board remote, Iterable<OutboxOp> ops) {
    var items = [...remote.items];
    final created = <BoardItem>[];
    for (final op in ops) {
      if (op.projectId != remote.projectId) continue;
      if (op.type == OutboxOpType.createIssue || op.type == OutboxOpType.createDraft) {
        // Already on GitHub (confirmed by a poll before the op left the queue).
        final real = op.payload['projectItemId'] as String?;
        if (real != null && items.any((i) => i.id == real)) continue;
        created.add(applyOne(op, null)!);
        continue;
      }
      final i = items.indexWhere((x) => x.id == op.itemId);
      if (i >= 0) {
        items[i] = applyOne(op, items[i]) ?? items[i];
        final pos = op.type == OutboxOpType.moveItem ? positionOf(op.payload) : null;
        if (pos != null) items = place(items, op.itemId, pos);
        continue;
      }
      final c = created.indexWhere((x) => x.id == op.itemId);
      if (c >= 0) created[c] = applyOne(op, created[c]) ?? created[c];
    }
    return remote.copyWith(items: [...items, ...created]);
  }
}

/// GitHub won: a queued local change was dropped because the card changed
/// on GitHub after the user last saw it.
@immutable
class SyncConflict {
  const SyncConflict({
    required this.projectId,
    required this.item,
    required this.type,
    required this.changed,
  });
  final String projectId;

  /// The card as GitHub has it now (null if it was deleted).
  final BoardItem? item;

  /// The kind of local change that was dropped.
  final OutboxOpType type;

  /// What changed on GitHub: `status`, `title`, `description`, `labels`,
  /// `assignees`, `type`, or `deleted`.
  final List<String> changed;

  /// e.g. `#58 changed on GitHub (title, labels); your edit was discarded.`
  String get message {
    final what = switch (type) {
      OutboxOpType.moveItem => 'move',
      OutboxOpType.editItem => 'edit',
      OutboxOpType.convertDraft => 'conversion',
      _ => 'change',
    };
    final name = item == null
        ? 'A card'
        : item!.number != null
        ? '#${item!.number}'
        : '"${item!.title}"';
    if (changed.contains('deleted')) return '$name was removed on GitHub; your $what was discarded.';
    return '$name changed on GitHub (${changed.join(', ')}); your $what was discarded.';
  }
}

List<String> _changedFields(Map<String, Object?> base, BoardItem remote) {
  bool listDiff(Object? a, List<String> b) {
    final l = (a as List<Object?>?)?.cast<String>() ?? const <String>[];
    return l.length != b.length || !l.toSet().containsAll(b);
  }

  return [
    if (base['statusOptionId'] != remote.statusOptionId) 'status',
    if (base['title'] != remote.title) 'title',
    if (base['body'] != remote.body) 'description',
    if (listDiff(base['labels'], remote.labels)) 'labels',
    if (listDiff(base['assignees'], remote.assignees)) 'assignees',
    if (base['kind'] != null && base['kind'] != remote.kind.name) 'type',
  ];
}

/// What [checkConflict] decided for one queued op.
sealed class ConflictCheck {
  const ConflictCheck();
}

/// Nothing changed on GitHub: send as planned.
final class NoConflict extends ConflictCheck {
  const NoConflict();
}

/// GitHub's copy is newer but nothing the user sees changed (a comment,
/// a reaction): keep the op and move its base up to [updatedAt].
final class Rebase extends ConflictCheck {
  const Rebase(this.updatedAt);
  final DateTime updatedAt;
}

/// GitHub wins: drop the op and tell the user.
final class GitHubWins extends ConflictCheck {
  const GitHubWins(this.conflict);
  final SyncConflict conflict;
}

/// The conflict rule. GitHub wins when its `updatedAt` is newer than the
/// op's base and a field the user sees differs; creates never conflict.
/// [remote] is GitHub's current copy of the card (null if it is gone).
ConflictCheck checkConflict(OutboxOp op, BoardItem? remote) {
  if (op.type == OutboxOpType.createIssue || op.type == OutboxOpType.createDraft) return const NoConflict();
  if (op.itemId.startsWith('local:')) return const NoConflict();
  final base = BoardOps.baseOf(op);
  final baseAt = BoardOps.baseUpdatedAt(op);
  if (base == null || baseAt == null) return const NoConflict();
  if (remote == null) {
    return GitHubWins(
      SyncConflict(projectId: op.projectId, item: null, type: op.type, changed: const ['deleted']),
    );
  }
  if (!remote.updatedAt.isAfter(baseAt)) return const NoConflict();
  final changed = _changedFields(base, remote);
  if (changed.isEmpty) return Rebase(remote.updatedAt);
  return GitHubWins(SyncConflict(projectId: op.projectId, item: remote, type: op.type, changed: changed));
}

enum BoardChangeKind { added, removed, moved, edited, linkedPr }

/// A difference between two polls of a board: what someone else changed on
/// GitHub. Turned into notifications by task 14.
@immutable
class BoardChange {
  const BoardChange({
    required this.projectId,
    required this.kind,
    required this.item,
    this.before,
    this.fields = const [],
    this.boardTitle = '',
    this.statusName,
  });
  final String projectId;

  /// The board's title, for messages.
  final String boardTitle;

  /// The name of the card's column after the change, if it has one.
  final String? statusName;
  final BoardChangeKind kind;

  /// The card after the change (before it, for [BoardChangeKind.removed]).
  final BoardItem item;
  final BoardItem? before;

  /// For [BoardChangeKind.edited]: `title`, `description`, `labels`, `assignees`, `type`.
  final List<String> fields;

  @override
  String toString() =>
      'BoardChange(${kind.name} ${item.number ?? item.id}${fields.isEmpty ? '' : ' $fields'})';
}

/// Changes between two GitHub copies of a board, in board order.
List<BoardChange> diffBoards(Board before, Board after) {
  final old = {for (final i in before.items) i.id: i};
  final names = {for (final c in after.columns) c.id: c.name};
  final out = <BoardChange>[];
  BoardChange change(
    BoardChangeKind kind,
    BoardItem item, {
    BoardItem? was,
    List<String> fields = const [],
  }) => BoardChange(
    projectId: after.projectId,
    kind: kind,
    item: item,
    before: was,
    fields: fields,
    boardTitle: after.title,
    statusName: names[item.statusOptionId],
  );
  for (final n in after.items) {
    final o = old.remove(n.id);
    if (o == null) {
      out.add(change(BoardChangeKind.added, n));
      continue;
    }
    if (o.statusOptionId != n.statusOptionId) {
      out.add(change(BoardChangeKind.moved, n, was: o));
    }
    final fields = _changedFields(BoardOps.base(o), n)..remove('status');
    if (fields.isNotEmpty) {
      out.add(change(BoardChangeKind.edited, n, was: o, fields: fields));
    }
    final a = o.linkedPr, b = n.linkedPr;
    if (b != null && (a?.number != b.number || a?.status != b.status)) {
      out.add(change(BoardChangeKind.linkedPr, n, was: o));
    }
  }
  for (final gone in old.values) {
    out.add(change(BoardChangeKind.removed, gone));
  }
  return out;
}
