import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('maskValues hides each value, longest first, and each line of a multi-line one', () {
    expect(maskValues('url=postgres://u:s3cr3t-value@db', ['s3cr3t-value']), 'url=postgres://u:***@db');
    expect(maskValues('ab abcdef', ['abc', 'abcdef']), 'ab ***');
    expect(maskValues('key line2 here', ['line1\nline2']), 'key *** here');
    // Too short to mask.
    expect(maskValues('on 1', ['on', '1']), 'on 1');
  });

  test('SecretLineMasker masks a value split across chunks and drops line ends', () {
    final m = SecretLineMasker(['s3cr3t-value']);
    expect(m.add('first\r\nthe s3cr'), ['first']);
    expect(m.add('3t-value is'), isEmpty);
    expect(m.add(' here\nnext'), ['the *** is here']);
    expect(m.close(), 'next');
    expect(m.close(), isNull);
  });
}
