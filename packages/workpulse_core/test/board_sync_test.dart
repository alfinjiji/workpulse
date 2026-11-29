import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final t0 = DateTime.utc(2026, 11, 29, 10);
  final item = BoardItem(
    id: 'PVTI_1',
    kind: BoardItemKind.issue,
    number: 58,
    title: 'S3 uploads',
    body: 'Multipart',
    statusOptionId: 'todo',
    labels: const ['backend'],
    assignees: const ['alfin'],
    updatedAt: t0,
  );
  Board board(List<BoardItem> items) =>
      Board(projectId: 'p', title: 'Roadmap', repo: const RepoRef('o', 'r'), columns: const [], items: items);
  OutboxOp op(OutboxOpType type, Map<String, Object?> payload, {int attempts = 0}) => OutboxOp(
    id: 'op-${payload.hashCode}',
    type: type,
    payload: payload,
    createdAt: t0,
    nextTryAt: t0,
    attempts: attempts,
  );

  group('BoardOps.apply (optimistic view)', () {
    test('a queued move and edit show at once, marked syncing', () {
      final view = BoardOps.apply(board([item]), [
        op(OutboxOpType.moveItem, BoardOps.move('p', item, 'done')),
        op(OutboxOpType.editItem, BoardOps.edit('p', item, const TaskPatch(title: 'S3 multipart'))),
      ]);
      final i = view.items.single;
      expect(i.statusOptionId, 'done');
      expect(i.title, 'S3 multipart');
      expect(i.body, 'Multipart');
      expect(i.syncState, SyncState.syncing);
    });

    test('a failed op shows sync failed with its message', () {
      final view = BoardOps.apply(board([item]), [
        op(OutboxOpType.moveItem, BoardOps.move('p', item, 'done'), attempts: kOutboxMaxAttempts),
      ]);
      expect(view.items.single.syncState, SyncState.failed);
      expect(view.items.single.syncError, "Move didn't sync to GitHub");
    });

    test('a new card shows on top, and later ops of it apply to it', () {
      final create = op(
        OutboxOpType.createIssue,
        BoardOps.create(
          'p',
          'local:a',
          const NewTask(title: ' Retry ', statusOptionId: 'todo', labels: ['x']),
        ),
      );
      final local = BoardOps.applyOne(create, null)!;
      final view = BoardOps.apply(board([item]), [
        create,
        op(OutboxOpType.moveItem, BoardOps.move('p', local, 'doing')),
      ]);
      expect(view.items.first.id, 'local:a');
      expect(view.items.first.isLocal, isTrue);
      expect(view.items.first.title, 'Retry');
      expect(view.items.first.statusOptionId, 'doing');
      expect(view.items.first.number, isNull);
    });

    test('a created card already in the poll is not shown twice', () {
      final create = op(OutboxOpType.createDraft, {
        ...BoardOps.create('p', 'local:a', const NewTask(title: 'Idea', statusOptionId: 'todo')),
        'projectItemId': 'PVTI_1',
      });
      expect(BoardOps.apply(board([item]), [create]).items, hasLength(1));
    });

    test('ops of other projects are ignored', () {
      final view = BoardOps.apply(board([item]), [
        op(OutboxOpType.moveItem, BoardOps.move('other', item, 'done')),
      ]);
      expect(view.items.single.statusOptionId, 'todo');
    });
  });

  group('conflict rule', () {
    final edit = op(OutboxOpType.editItem, BoardOps.edit('p', item, const TaskPatch(title: 'Mine')));

    test('no conflict while GitHub is not newer than the base', () {
      expect(checkConflict(edit, item), isA<NoConflict>());
      expect(checkConflict(edit, item.copyWith(title: 'Theirs')), isA<NoConflict>()); // same updatedAt
    });

    test('GitHub wins when it is newer and a field changed; the message says what', () {
      final theirs = item.copyWith(
        title: 'Theirs',
        labels: ['backend', 'bug'],
        updatedAt: t0.add(const Duration(minutes: 1)),
      );
      final r = checkConflict(edit, theirs);
      expect(r, isA<GitHubWins>());
      final c = (r as GitHubWins).conflict;
      expect(c.changed, ['title', 'labels']);
      expect(c.message, '#58 changed on GitHub (title, labels); your edit was discarded.');
    });

    test('a newer copy with nothing visible changed rebases instead', () {
      final later = t0.add(const Duration(minutes: 1));
      final r = checkConflict(edit, item.copyWith(updatedAt: later));
      expect(r, isA<Rebase>());
      expect((r as Rebase).updatedAt, later);
    });

    test('a move conflicts when the card was moved on GitHub', () {
      final move = op(OutboxOpType.moveItem, BoardOps.move('p', item, 'done'));
      final r = checkConflict(
        move,
        item.copyWith(statusOptionId: 'doing', updatedAt: t0.add(const Duration(seconds: 1))),
      );
      expect((r as GitHubWins).conflict.message, '#58 changed on GitHub (status); your move was discarded.');
    });

    test('a card deleted on GitHub drops the op', () {
      final r = checkConflict(edit, null);
      expect((r as GitHubWins).conflict.message, 'A card was removed on GitHub; your edit was discarded.');
    });

    test('creates and local cards never conflict', () {
      final create = op(
        OutboxOpType.createIssue,
        BoardOps.create('p', 'local:a', const NewTask(title: 'x', statusOptionId: 'todo')),
      );
      expect(checkConflict(create, null), isA<NoConflict>());
    });
  });

  group('diffBoards (poll → change events)', () {
    test('added, removed, moved, edited and linked PR changes', () {
      final other = item.copyWith(id: 'PVTI_2', number: 59, title: 'Domains');
      final gone = item.copyWith(id: 'PVTI_3', number: 60);
      final before = board([item, other, gone]);
      final after = board([
        item.copyWith(
          statusOptionId: 'done',
          title: 'S3 multipart',
          linkedPr: const LinkedPr(number: 71, status: LinkedPrStatus.checksFailed),
        ),
        other,
        item.copyWith(id: 'PVTI_4', number: 61),
      ]);
      final changes = diffBoards(before, after);
      expect(changes.map((c) => '${c.kind.name}:${c.item.number}'), [
        'moved:58',
        'edited:58',
        'linkedPr:58',
        'added:61',
        'removed:60',
      ]);
      expect(changes[0].before!.statusOptionId, 'todo');
      expect(changes[1].fields, ['title']);
    });

    test('an unchanged board has no changes', () {
      expect(diffBoards(board([item]), board([item])), isEmpty);
    });
  });

  test('TaskPatch merges and round-trips JSON', () {
    const a = TaskPatch(title: 'A', labels: ['x']);
    final m = a.merge(const TaskPatch(body: 'B', labels: []));
    expect(m.toJson(), {'title': 'A', 'body': 'B', 'labels': <String>[]});
    expect(TaskPatch.fromJson(m.toJson()).labels, isEmpty);
    expect(const TaskPatch().isEmpty, isTrue);
  });
}
