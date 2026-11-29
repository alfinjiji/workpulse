import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/sync/db_outbox_store.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('settings round-trip and overwrite', () async {
    expect(await db.getSetting('pulls.filter'), isNull);
    await db.setSetting('pulls.filter', '{"states":["open"]}');
    expect(await db.getSetting('pulls.filter'), '{"states":["open"]}');
    await db.setSetting('pulls.filter', '{"states":["all"]}');
    expect(await db.getSetting('pulls.filter'), '{"states":["all"]}');
    await db.deleteSetting('pulls.filter');
    expect(await db.getSetting('pulls.filter'), isNull);
  });

  test('watchSetting emits changes', () async {
    final values = db.watchSetting('theme').take(2).toList();
    await Future<void>.delayed(Duration.zero);
    await db.setSetting('theme', 'dark');
    expect(await values, [null, 'dark']);
  });

  test('runtime state supports switch_in_progress recovery markers', () async {
    await db.setRuntime('switch_in_progress', 'nestofar->core-be');
    expect(await db.getRuntime('switch_in_progress'), 'nestofar->core-be');
    await db.clearRuntime('switch_in_progress');
    expect(await db.getRuntime('switch_in_progress'), isNull);
  });

  test('outbox rows round-trip, oldest first, and leave on remove', () async {
    final store = DbOutboxStore(db);
    final t = DateTime.utc(2026, 11, 29, 10);
    OutboxOp op(String id, DateTime at) => OutboxOp(
      id: id,
      type: OutboxOpType.moveItem,
      payload: const {'projectId': 'p', 'itemId': 'i', 'statusOptionId': 'done'},
      createdAt: at,
      nextTryAt: at,
    );
    await store.put(op('b', t.add(const Duration(seconds: 1))));
    await store.put(op('a', t));
    await store.put(
      op(
        'b',
        t.add(const Duration(seconds: 1)),
      ).copyWith(attempts: 3, lastError: 'offline', lastErrorKind: OutboxErrorKind.offline),
    );
    final all = await store.all();
    expect(all.map((o) => o.id), ['a', 'b']);
    expect(all[1].attempts, 3);
    expect(all[1].lastErrorKind, OutboxErrorKind.offline);
    expect(all[1].payload['statusOptionId'], 'done');
    await store.remove('a');
    expect((await store.all()).map((o) => o.id), ['b']);
  });
}
