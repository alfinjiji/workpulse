import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('round-trips through JSON', () {
    final s = const AppSettings().copyWith(
      confirmProd: false,
      autoLockMinutes: 60,
      notify: {...const AppSettings().notify, NotificationCategory.board: false},
      dnd: true,
      queueWaitMinutes: 30,
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.queueWaitMinutes, 30);
    expect(const AppSettings().queueWaitMinutes, 15);
    expect(back.notifies(NotificationCategory.pipelines), isTrue);
    expect(back.confirmProd, isFalse);
    expect(back.autoLockMinutes, 60);
    expect(back.notifies(NotificationCategory.board), isFalse);
    expect(back.notifies(NotificationCategory.containers), isTrue);
    expect(back.dnd, isTrue);
  });

  test('bad or partial JSON falls back to defaults', () {
    expect(AppSettings.fromJson('nope').autoLockMinutes, 15);
    final s = AppSettings.fromJson({'autoLockMinutes': 'x', 'startOnLogin': false});
    expect(s.autoLockMinutes, 15);
    expect(s.startOnLogin, isFalse);
  });

  test('do-not-disturb windows, including past midnight', () {
    const off = AppSettings();
    expect(off.inDnd(23), isFalse);
    final night = const AppSettings().copyWith(dnd: true, dndFromHour: 22, dndToHour: 8);
    expect(night.inDnd(23), isTrue);
    expect(night.inDnd(3), isTrue);
    expect(night.inDnd(8), isFalse);
    expect(night.inDnd(12), isFalse);
    final day = const AppSettings().copyWith(dnd: true, dndFromHour: 12, dndToHour: 14);
    expect(day.inDnd(13), isTrue);
    expect(day.inDnd(14), isFalse);
  });
}
