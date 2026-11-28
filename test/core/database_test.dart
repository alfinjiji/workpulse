import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';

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
}
