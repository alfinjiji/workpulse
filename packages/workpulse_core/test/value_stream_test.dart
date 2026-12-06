import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('a change made while the listener is paused is not lost', () async {
    final s = ValueStream<bool>(false);
    final seen = <bool>[];
    final sub = s.stream.listen(seen.add)..pause();
    s.value = true; // before the listener ever ran
    sub.resume();
    await pumpEventQueue();
    expect(seen, [false, true]);
    await sub.cancel();
  });

  test('a new listener gets the latest value first', () async {
    final s = ValueStream<int>(1)..value = 2;
    expect(await s.stream.first, 2);
  });
}
