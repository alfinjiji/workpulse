import 'dart:async';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// A clock the test moves by hand.
class Clock {
  DateTime t = DateTime.utc(2026, 11, 29, 10);
  DateTime now() => t;
  void advance(Duration d) => t = t.add(d);
}

void main() {
  late Clock clock;
  late MemoryOutboxStore store;
  late List<OutboxOp> sent;
  late List<AppResult<Map<String, Object?>>> replies;
  late OutboxWorker worker;

  OutboxWorker make({OutboxSender? send}) => OutboxWorker(
    store: store,
    now: clock.now,
    send:
        send ??
        (op, _) async {
          sent.add(op);
          return replies.isEmpty ? const Ok({}) : replies.removeAt(0);
        },
  );

  setUp(() {
    clock = Clock();
    store = MemoryOutboxStore();
    sent = [];
    replies = [];
    worker = make();
  });
  tearDown(() => worker.dispose());

  Map<String, Object?> move(String item, String to) => {
    'projectId': 'p',
    'itemId': item,
    'statusOptionId': to,
  };

  test('sends right away and leaves the queue on success', () async {
    final confirmed = <OutboxEvent>[];
    worker.events.listen(confirmed.add);
    await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
    await worker.drain();
    expect(sent.single.payload['statusOptionId'], 'done');
    expect(worker.ops, isEmpty);
    expect(store.ops, isEmpty);
    expect(confirmed.whereType<OutboxConfirmed>(), hasLength(1));
  });

  test('backs off 2 s, 4 s, 8 s, 16 s and fails after 5 attempts', () async {
    replies.addAll(List.filled(5, const Err(NetworkFailure())));
    await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
    await worker.drain();
    final waits = <Duration>[];
    for (var i = 1; i < kOutboxMaxAttempts; i++) {
      final op = worker.ops.single;
      expect(op.attempts, i);
      expect(op.failed, isFalse);
      expect(op.lastError, 'Network unavailable');
      waits.add(op.nextTryAt.difference(clock.t));
      // Not due yet: nothing is sent.
      await worker.drain();
      expect(sent, hasLength(i));
      clock.advance(waits.last);
      await worker.drain();
    }
    expect(waits, [
      for (final s in [2, 4, 8, 16]) Duration(seconds: s),
    ]);
    expect(sent, hasLength(5));
    final failed = worker.ops.single;
    expect(failed.failed, isTrue);
    expect(store.ops[failed.id]!.attempts, 5); // persisted

    // Failed ops wait for Retry, however long.
    clock.advance(const Duration(hours: 1));
    await worker.drain();
    expect(sent, hasLength(5));

    await worker.retry(failed.id);
    expect(sent, hasLength(6));
    expect(worker.ops, isEmpty);
  });

  test('back-off is capped', () {
    const b = Backoff();
    expect(b.after(1), const Duration(seconds: 2));
    expect(b.after(20), const Duration(minutes: 5));
  });

  test('a permanent failure stops at once; rate limits wait for the reset without counting', () async {
    replies.add(const Err(NotFoundFailure('gone')));
    await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
    await worker.drain();
    expect(worker.ops.single.failed, isTrue);
    expect(worker.ops.single.lastErrorKind, OutboxErrorKind.permanent);

    final reset = clock.t.add(const Duration(minutes: 20));
    replies.add(Err(RateLimitedFailure(reset)));
    await worker.enqueue(OutboxOpType.moveItem, move('i2', 'done'));
    await worker.drain();
    final limited = worker.ops.firstWhere((o) => o.itemId == 'i2');
    expect(limited.attempts, 0);
    expect(limited.nextTryAt, reset);
  });

  test('ops of one card go in order; a waiting op holds back later ones of that card only', () async {
    replies.add(const Err(NetworkFailure()));
    await worker.enqueue(OutboxOpType.editItem, {'projectId': 'p', 'itemId': 'i1', 'patch': {}});
    await worker.drain();
    await worker.enqueue(OutboxOpType.convertDraft, {'projectId': 'p', 'itemId': 'i1'});
    await worker.enqueue(OutboxOpType.moveItem, move('i2', 'done'));
    await worker.drain();
    expect(sent.map((o) => '${o.type.name}:${o.itemId}'), ['editItem:i1', 'moveItem:i2']);

    clock.advance(const Duration(seconds: 2));
    await worker.drain();
    expect(sent.map((o) => '${o.type.name}:${o.itemId}').skip(2), ['editItem:i1', 'convertDraft:i1']);
  });

  group('idempotency', () {
    test('a newer move replaces an unsent move of the same card', () async {
      // While another card's op is in flight, three moves of i1 pile up.
      final gate = Completer<void>();
      await worker.dispose();
      worker = make(
        send: (op, _) async {
          sent.add(op);
          if (op.itemId == 'i0') await gate.future;
          return const Ok({});
        },
      );
      await worker.enqueue(OutboxOpType.moveItem, move('i0', 'done'));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'doing'));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'review'));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
      expect(worker.ops, hasLength(2));
      gate.complete();
      await worker.drain();
      expect(sent.map((o) => '${o.itemId}:${o.payload['statusOptionId']}'), ['i0:done', 'i1:done']);
      expect(store.ops, isEmpty);
    });

    test('a move after a failed one replaces it and starts fresh', () async {
      replies.addAll(List.filled(5, const Err(NetworkFailure())));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'doing'));
      await worker.drain();
      expect(worker.ops.single.attempts, 1);
      replies.clear();
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
      await worker.drain();
      expect(sent.map((o) => o.payload['statusOptionId']), ['doing', 'done']);
      expect(worker.ops, isEmpty);
    });

    test('unsent edits merge', () async {
      replies.add(const Err(NetworkFailure()));
      final edit = {'projectId': 'p', 'itemId': 'i1'};
      await worker.enqueue(OutboxOpType.editItem, {
        ...edit,
        'patch': {'title': 'A'},
      }, mergePayload: BoardOps.mergeEdit);
      await worker.drain();
      await worker.enqueue(OutboxOpType.editItem, {
        ...edit,
        'patch': {'body': 'B'},
      }, mergePayload: BoardOps.mergeEdit);
      expect(worker.ops, hasLength(1));
      expect(BoardOps.patchOf(worker.ops.single.payload).toJson(), {'title': 'A', 'body': 'B'});
    });

    test('a move does not fold into an older move when another op of the card is in between', () async {
      replies.add(const Err(NetworkFailure()));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'doing'));
      await worker.drain();
      await worker.enqueue(OutboxOpType.editItem, {'projectId': 'p', 'itemId': 'i1', 'patch': {}});
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
      expect(worker.ops.map((o) => o.type), [
        OutboxOpType.moveItem,
        OutboxOpType.editItem,
        OutboxOpType.moveItem,
      ]);
    });

    test('concurrent drains send an op once', () async {
      final gate = Completer<void>();
      await worker.dispose();
      worker = make(
        send: (op, _) async {
          sent.add(op);
          await gate.future;
          return const Ok({});
        },
      );
      await worker.load();
      final first = worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
      await first;
      final drains = [worker.drain(), worker.drain(), worker.drain()];
      gate.complete();
      await Future.wait(drains);
      expect(sent, hasLength(1));
    });

    test('a multi-step op resumes from its checkpoint instead of repeating a step', () async {
      var creates = 0;
      var adds = 0;
      await worker.dispose();
      worker = make(
        send: (op, checkpoint) async {
          if (op.payload['issueId'] == null) {
            creates++;
            await checkpoint({'issueId': 'I_1'});
          }
          adds++;
          if (adds == 1) return const Err(NetworkFailure()); // lost after the issue was made
          return const Ok({'itemId': 'PVTI_1'});
        },
      );
      await worker.enqueue(OutboxOpType.createIssue, {'projectId': 'p', 'itemId': 'local:x'});
      await worker.drain();
      expect(worker.ops.single.payload['issueId'], 'I_1');
      clock.advance(const Duration(seconds: 2));
      await worker.drain();
      expect(creates, 1);
      expect(adds, 2);
      expect(worker.ops, isEmpty);
    });

    test('queued ops survive a restart and are sent once', () async {
      replies.add(const Err(NetworkFailure()));
      await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
      await worker.drain();
      await worker.dispose();

      worker = make();
      await worker.start();
      expect(worker.ops.single.attempts, 1); // still waiting for its back-off
      clock.advance(const Duration(seconds: 2));
      await worker.drain();
      expect(sent, hasLength(2));
      expect(store.ops, isEmpty);
      await worker.drain();
      expect(sent, hasLength(2));
    });
  });

  test('retryOffline re-sends only ops that failed for lack of a connection', () async {
    replies.addAll([const Err(NetworkFailure()), const Err(NotFoundFailure())]);
    await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
    await worker.enqueue(OutboxOpType.moveItem, move('i2', 'done'));
    await worker.drain();
    expect(sent, hasLength(2));
    await worker.retryOffline();
    expect(sent.map((o) => o.itemId), ['i1', 'i2', 'i1']);
    expect(worker.ops.single.itemId, 'i2');
  });

  test('rewrite swaps a local id in later ops', () async {
    replies.add(const Err(NetworkFailure()));
    await worker.enqueue(OutboxOpType.createIssue, {'projectId': 'p', 'itemId': 'local:a'});
    await worker.drain();
    await worker.enqueue(OutboxOpType.moveItem, move('local:a', 'done'));
    await worker.rewrite((o) => o.type == OutboxOpType.moveItem, (o) => {...o.payload, 'itemId': 'PVTI_9'});
    expect(worker.ops.last.itemId, 'PVTI_9');
    expect(store.ops[worker.ops.last.id]!.itemId, 'PVTI_9');
  });

  test('discard drops an op without sending it', () async {
    replies.add(const Err(NetworkFailure()));
    final op = await worker.enqueue(OutboxOpType.moveItem, move('i1', 'done'));
    await worker.drain();
    await worker.discard(op.id);
    clock.advance(const Duration(minutes: 1));
    await worker.drain();
    expect(sent, hasLength(1));
    expect(store.ops, isEmpty);
  });
}
