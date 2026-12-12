import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('drops private CSI m sequences and keeps real styling', () {
    final f = PrivateSgrFilter();
    expect(f.add('\x1b[>4;2ma\x1b[?4mb\x1b[>4mc'), 'abc');
    expect(f.add('\x1b[4mu\x1b[0m\x1b[?2004h'), '\x1b[4mu\x1b[0m\x1b[?2004h');
  });

  test('handles a sequence split at any point', () {
    const text = 'x\x1b[>4;2my';
    for (var i = 0; i <= text.length; i++) {
      final f = PrivateSgrFilter();
      expect(f.add(text.substring(0, i)) + f.add(text.substring(i)), 'xy', reason: 'split at $i');
    }
  });

  test('does not hold back output forever', () {
    final long = '\x1b[?${'1;' * 60}';
    expect(PrivateSgrFilter().add(long), long);
  });
}
